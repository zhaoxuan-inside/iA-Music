/// CollectRunner 提取管道测试：FakeRuntime 驱动的 source 插件 + 真下载落盘 + 真扫描入库。
///
/// 覆盖：直链下载、插件单曲目/多曲目拆分/指定子曲目、歌词随带、失败路径、
/// 僵尸回收、归歌单。平台知识在 FakeSession 的契约应答里（形态 = docs/PLUGIN.md §3.2）。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/abstract/repository/library_repository.dart';
import 'package:ia_music/abstract/repository/collect_repository.dart';
import 'package:ia_music/abstract/repository/playlist_repository.dart';
import 'package:ia_music/base/storage/database.dart';
import 'package:ia_music/abstract/models/track.dart';
import 'package:ia_music/abstract/plugin_core/plugin_registry.dart';
import 'package:ia_music/abstract/plugin_core/plugin_runtime.dart';
import 'package:ia_music/service/collect/collect_service.dart';
import 'package:ia_music/service/collect/source_plugins.dart';
import 'package:ia_music/service/library/scan_service.dart';

/// 夹具音频字节（探曲01.mp3，带真实 tag）——下载落盘后由真扫描链路解析。
final Uint8List _fixture =
    File('test/fixtures/library_smoke/探曲01.mp3').readAsBytesSync();

const _fakePluginSource = '''
/*!
{ "id": "test.fake-source", "name": "假音频源", "version": "1.0.0", "api": 1,
  "capabilities": ["source"] }
*/
async function match(url) { return url.indexOf('fake.test') >= 0 ? { id: url } : null; }
async function search() { return { items: [] }; }
async function resolve() { return {}; }
async function stream() { return {}; }
async function lyrics() { return null; }
async function authKind() { return { kind: 'none' }; }
async function authStatus() { return { loggedIn: true, account: 'fake' }; }
async function authStart() { return {}; }
async function authPoll() { return {}; }
async function authImport() { return {}; }
async function authLogout() { return {}; }
''';

/// 契约应答可编程的假会话：行为由 [resolvePages]/[failResolve]/[lyricsText] 决定。
class FakeSession implements PluginSession {
  int serverPort = 0;

  /// 子曲目列表（id/title/artist）——resolve 应答的 tracks。
  List<Map<String, Object?>> resolvePages = const [];

  String? lyricsText;
  bool failResolve = false;

  /// 只失败前 N 次 resolve（>0 时）——验证宿主对瞬态失败的重试语义。
  int failResolveTimes = 0;
  int _resolveCalls = 0;
  final List<String> _logs = <String>[];

  int get resolveCalls => _resolveCalls;

  @override
  Future<Object?> call(String fn, List<Object?> args, {Duration? timeout}) async {
    switch (fn) {
      case 'match':
        final url = '${args[0]}';
        return url.contains('fake.test') ? {'id': url} : null;
      case 'resolve':
        _resolveCalls++;
        if (failResolve || _resolveCalls <= failResolveTimes) {
          throw Exception('插件解析失败');
        }
        return {
          'title': '测试视频',
          'artist': '测试UP',
          'durationSec': 180,
          'tracks': resolvePages,
        };
      case 'stream':
        final id = '${args[0]}';
        return {
          'url': 'http://127.0.0.1:$serverPort/audio/$id',
          'ext': 'mp3',
          'headers': <String, Object?>{},
        };
      case 'lyrics':
        return lyricsText == null ? null : {'synced': lyricsText};
      default:
        return null;
    }
  }

  @override
  List<String> get logs => _logs;
  @override
  void dispose() {}
}

class FakeRuntime implements PluginRuntimePort {
  final FakeSession session = FakeSession();

  @override
  Future<PluginSession> open(InstalledPlugin plugin) async => session;
}

void main() {
  late IaDatabase db;
  late Directory rootDir;
  late Directory pluginDir;
  late FakeRuntime runtime;
  late PluginRegistry registry;
  late SourcePlugins sources;
  late CollectRunner runner;
  late HttpServer fileServer;

  /// 回调捕获：失败/软失败原文（此前这些错误无声蒸发）
  final taskErrors = <String>[];
  final softErrors = <String>[];

  FakeSession fake() => runtime.session;

  setUp(() async {
    taskErrors.clear();
    softErrors.clear();
    db = IaDatabase.connect(NativeDatabase.memory());
    await db.customSelect('SELECT 1').get();
    rootDir = Directory.systemTemp.createTempSync('ia_collect');
    pluginDir = Directory.systemTemp.createTempSync('ia_plugin_reg');
    registry = PluginRegistry(dir: pluginDir.path);
    runtime = FakeRuntime();
    sources = SourcePlugins(registry, runtime);
    runner = CollectRunner(LibraryRepository(db), CollectRepository(db), PlaylistRepository(db), ScanService(LibraryRepository(db)),
        cacheDir: rootDir.path, sources: sources,
        onTaskError: (title, e, st) => taskErrors.add('$title: $e'),
        onTaskSoftError: (source, e) => softErrors.add('$source: $e'));
    await db.libraryDao.addRoot(rootDir.path);
    await registry
        .installFromSource(_fakePluginSource)
        .then((_) => sources.reset());

    fileServer = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(fileServer.close);
    fileServer.listen((req) async {
      req.response.add(_fixture);
      await req.response.close();
    });
    fake().serverPort = fileServer.port;
    addTearDown(() => pluginDir.deleteSync(recursive: true));
  });

  tearDown(() async {
    await db.close();
    rootDir.deleteSync(recursive: true);
  });

  Future<List<CollectTaskRow>> tasks() => db.collectDao.watchAll().first;
  Future<List<Track>> tracks() =>
      db.libraryDao.watchTracks(sort: TrackSort.title).first;

  Map<String, Object?> track(int i, String title, String artist) =>
      {'id': 'track-$i', 'title': title, 'artist': artist};

  test('直链：HTTP 下载 → 重扫入库 → done', () async {
    await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${fileServer.port}/song.mp3',
        title: '直链歌', artist: '');

    await runner.runOnce();

    final all = await tasks();
    expect(all.single.status, CollectStatusCol.done);
    expect(all.single.filePath, isNotNull);
    expect(await tracks(), hasLength(1));
  });

  test('同名冲突：永不覆盖——既有文件字节保留，新件换唯一名并存', () async {
    // 两个不同 URL、不同内容、同名（同 title/artist）：曾经第二个会直接
    // 覆盖第一个（deleteSync + rename），用户已有文件字节级无声丢失。
    final other =
        File('test/fixtures/library_smoke/探曲02.mp3').readAsBytesSync();
    final varied = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(varied.close);
    varied.listen((req) async {
      req.response
          .add(req.uri.path.endsWith('/b.mp3') ? other : _fixture);
      await req.response.close();
    });

    await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${varied.port}/a.mp3',
        title: '冲突歌', artist: '');
    await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${varied.port}/b.mp3',
        title: '冲突歌', artist: '');

    final (processed, failed) = await runner.runOnce();
    expect((processed, failed), (2, 0));

    final all = await tasks();
    expect(all.every((t) => t.status == CollectStatusCol.done), isTrue);
    expect(all.map((t) => t.filePath).toSet(), hasLength(2),
        reason: '同名不同内容 → 各自唯一名，两任务指向不同文件');

    // 既有文件字节原样保留（曾经在这里被覆盖）
    final first = all.firstWhere((t) => t.filePath!.endsWith('冲突歌.mp3'));
    expect(File(first.filePath!).readAsBytesSync(), equals(_fixture),
        reason: '先发布的文件不被后发布的覆盖');

    final published = rootDir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => !n.startsWith('dl_') && !n.startsWith('lrc_'))
        .toList();
    expect(published, hasLength(2), reason: '两个文件并存于音乐目录');
    expect(published.where((n) => n.startsWith('冲突歌-')), hasLength(1),
        reason: '冲突件自动换唯一名');
    expect(await tracks(), hasLength(2), reason: '两文件各自入库，不产生覆盖');
  });

  test('同内容去重：重复任务不产生第二个文件，复用既有路径', () async {
    // 不同 URL 返回相同字节：曾几何时同名覆盖恰好保住单文件，但语义是
    // 「赌内容不同才换名」；现在是显式去重——同内容复用，异内容并存。
    await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${fileServer.port}/a.mp3',
        title: '重复歌', artist: '');
    await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${fileServer.port}/b.mp3',
        title: '重复歌', artist: '');

    final (processed, failed) = await runner.runOnce();
    expect((processed, failed), (2, 0));

    final all = await tasks();
    expect(all.every((t) => t.status == CollectStatusCol.done), isTrue);
    expect(all.map((t) => t.filePath).toSet(), hasLength(1),
        reason: '同内容 → 第二个任务复用既有文件路径');
    expect(await tracks(), hasLength(1), reason: '库中只有一个文件一条曲目');

    final published = rootDir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((n) => !n.startsWith('dl_') && !n.startsWith('lrc_'))
        .toList();
    expect(published, ['重复歌.mp3'], reason: '唯一发布件，无 tmp 残留');
  });

  test('插件失败：onTaskError 带错误原文 + 任务行 errorText 落库', () async {
    fake().failResolve = true;
    await db.collectDao
        .enqueue('test.fake-source', 'https://fake.test/video/BV1FAIL1');

    final (processed, failed) = await runner.runOnce();

    expect((processed, failed), (1, 1), reason: 'runOnce 返回轮次统计');
    final all = await tasks();
    expect(all.single.status, CollectStatusCol.failed);
    expect(all.single.errorText, contains('插件解析失败'),
        reason: '失败原因原文落任务行（详情页可见）');
    expect(taskErrors, hasLength(1), reason: '失败原文经回调上抛（state 层接日志）');
    expect(taskErrors.single, contains('插件解析失败'));
    expect(softErrors, isEmpty);
    expect(fake().resolveCalls, 2, reason: '恒失败也要重试一次才放弃');
  });

  test('直链死地址：下载异常不再被吞——回调 + errorText 双落', () async {
    // 已关闭的端口：连接拒绝（真实网络失败形态）
    final dead = await HttpServer.bind('127.0.0.1', 0);
    final deadPort = dead.port;
    await dead.close();

    await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:$deadPort/gone.mp3',
        title: '死链歌', artist: '');

    final (processed, failed) = await runner.runOnce();

    expect((processed, failed), (1, 1));
    final all = await tasks();
    expect(all.single.status, CollectStatusCol.failed);
    expect(all.single.errorText, isNotNull, reason: '下载失败原文落任务行');
    expect(taskErrors, hasLength(1), reason: '曾经这里是静默吞点');
  });

  test('暂停 pending 任务：runOnce 跳过；resume 后可跑', () async {
    final id = await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${fileServer.port}/paused.mp3',
        title: '暂停歌', artist: '');
    await db.collectDao.pauseTask(id);

    final (processed, failed) = await runner.runOnce();

    expect((processed, failed), (0, 0), reason: 'paused 不入轮');
    expect((await tasks()).single.status, CollectStatusCol.paused,
        reason: '下一轮/重启不复活');

    await db.collectDao.resumeTask(id);
    final (p2, f2) = await runner.runOnce();
    expect((p2, f2), (1, 0));
    expect((await tasks()).single.status, CollectStatusCol.done);
  });

  test('运行中暂停：取消令牌中断下载 → paused + tmp 清理 + 不算失败', () async {
    // 慢速源：每 300ms 一个 chunk——给取消留时间窗（停滞看门狗 30s 不误伤）
    final slow = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(slow.close);
    slow.listen((req) async {
      try {
        for (var i = 0; i < 50; i++) {
          req.response.add(List<int>.filled(1024, 1));
          await req.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        await req.response.close();
      } on Object {
        // 客户端取消后连接断开——服务端侧写失败无害
      }
    });
    final id = await db.collectDao.enqueue(
        'direct', 'http://127.0.0.1:${slow.port}/slow.mp3',
        title: '慢歌', artist: '');

    final round = runner.runOnce();
    // 等任务进入 running（上限 5s 防挂死）
    for (var i = 0; i < 50; i++) {
      final row = await db.collectDao.taskById(id);
      if (row?.status == CollectStatusCol.running) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect((await db.collectDao.taskById(id))!.status,
        CollectStatusCol.running);

    runner.cancelTask(id);
    final (processed, failed) = await round;

    expect((processed, failed), (1, 0), reason: '取消不算失败');
    final all = await tasks();
    expect(all.single.status, CollectStatusCol.paused);
    expect(taskErrors, isEmpty, reason: '取消不上报错误');
    expect(
        rootDir.listSync().where((f) => f.path.contains('dl_direct_$id.')),
        isEmpty,
        reason: '取消后临时残留清理');
  });

  test('插件单曲目：resolve → stream → 宿主下载 → 入库 → 归歌单', () async {
    fake().resolvePages = [track(1, 'P1', '测试UP')];
    final playlistId = await db.playlistDao.createPlaylist('提取单');
    await db.collectDao.enqueue(
        'test.fake-source', 'https://fake.test/video/BV1TEST12345',
        playlistId: playlistId);

    await runner.runOnce();

    final all = await tasks();
    expect(all.single.status, CollectStatusCol.done);
    final pts = await db.playlistDao.watchPlaylistTracks(playlistId).first;
    expect(pts, hasLength(1));
    expect(await tracks(), hasLength(1));
  });

  test('插件多曲目：自动拆分（首曲重定向 + 其余入队）→ 全部 done，解析只一次', () async {
    fake().resolvePages = [
      track(1, '001.周杰伦-爱在西元前', '测试UP'),
      track(2, '002.周杰伦-安静', '测试UP'),
    ];
    await db.collectDao
        .enqueue('test.fake-source', 'https://fake.test/video/BV1TEST12345');

    await runner.runOnce();

    final all = await tasks();
    expect(all, hasLength(2), reason: '第二曲应被拆分入队');
    expect(all.map((t) => t.status), everyElement(CollectStatusCol.done));
    expect(
        all.map((t) => t.url),
        unorderedEquals([
          'https://fake.test/video/BV1TEST12345#ia-track=1',
          'https://fake.test/video/BV1TEST12345#ia-track=2',
        ]));
    expect(await tracks(), hasLength(2));
    expect(fake().resolveCalls, 1, reason: '同一链接的元数据缓存：两个任务只 resolve 一次');
  });

  test('插件带 #ia-track 片段：只提取指定子曲目，不拆分', () async {
    fake().resolvePages = [
      track(1, 'P1', '测试UP'),
      track(2, 'P2', '测试UP'),
    ];
    await db.collectDao.enqueue('test.fake-source',
        'https://fake.test/video/BV1TEST12345#ia-track=2');

    await runner.runOnce();

    final all = await tasks();
    expect(all, hasLength(1));
    expect(all.single.status, CollectStatusCol.done);
    expect(await tracks(), hasLength(1));
  });

  test('插件随带歌词：LRC 落盘并挂到曲目', () async {
    fake().resolvePages = [track(1, '歌词歌', '测试UP')];
    fake().lyricsText = '[00:01.00]测试歌词\n';
    await db.collectDao
        .enqueue('test.fake-source', 'https://fake.test/video/BV1TEST12345');

    await runner.runOnce();

    final all = await tasks();
    expect(all.single.status, CollectStatusCol.done);
    final filePath = all.single.filePath!;
    final dot = filePath.lastIndexOf('.');
    final lrcTarget = dot > 0
        ? '${filePath.substring(0, dot)}.lrc'
        : '$filePath.lrc';
    expect(File(lrcTarget).readAsStringSync(), contains('测试歌词'));
    final ts = await tracks();
    expect(ts, hasLength(1));
    final meta = await db.lyricsDao.metaOf(ts.single.id);
    expect(meta?.lrcPath, lrcTarget, reason: '歌词表挂接到 LRC 文件');
  });

  test('插件解析失败：任务标记 failed，不中断后续轮次', () async {
    fake().failResolve = true;
    await db.collectDao
        .enqueue('test.fake-source', 'https://fake.test/video/BV1TEST12345');

    await runner.runOnce();

    final all = await tasks();
    expect(all.single.status, CollectStatusCol.failed);
    expect(await tracks(), isEmpty);
  });

  test('resolve 瞬态失败：宿主重试一次后成功，不打成任务失败', () async {
    // 真实形态：设备 DNS/网络抖动（Failed host lookup）通常只影响首次触达
    fake().failResolveTimes = 1;
    fake().resolvePages = [track(1, '抖动歌', '测试UP')];
    await db.collectDao
        .enqueue('test.fake-source', 'https://fake.test/video/BV1RETRY1');

    final (processed, failed) = await runner.runOnce();

    expect((processed, failed), (1, 0));
    final all = await tasks();
    expect(all.single.status, CollectStatusCol.done);
    expect(fake().resolveCalls, 2, reason: '首次失败后短重试一次');
    expect(taskErrors, isEmpty);
    expect(await tracks(), hasLength(1));
  });

  test('未安装的来源插件：任务 failed', () async {
    await db.collectDao
        .enqueue('test.not-installed', 'https://fake.test/video/BV1TEST12345');

    await runner.runOnce();

    expect((await tasks()).single.status, CollectStatusCol.failed);
  });

  test('僵尸 running 任务（App 中途死亡）：开轮自动回收重跑', () async {
    fake().resolvePages = [track(1, 'P1', '测试UP')];
    final id = await db.collectDao
        .enqueue('test.fake-source', 'https://fake.test/video/BV1TEST12345');
    // 模拟死亡现场：任务停在 running/85%，文件没落盘
    await db.collectDao.setStatus(id, CollectStatusCol.running);
    await db.collectDao.setProgress(id, 85);

    await runner.runOnce();

    final all = await tasks();
    expect(all.single.status, CollectStatusCol.done);
    expect(await tracks(), hasLength(1));
  });
}
