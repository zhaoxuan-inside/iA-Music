/// 内置域插件验收测试：direct / recognize / lrclib / cover / yamnet。
///
/// 五个内置插件是 8 个处理磁贴的能力面（识别链一条产出四阶段）——
/// 验收点：契约行为正确（直链认领/透传）、健康门纪律（通过 90s/未通过
/// 30s 缓存、不健康快速短路不硬试）、路由兜底（空注册表也能认领直链）。
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/abstract/repository/library_repository.dart';
import 'package:ia_music/abstract/repository/vector_repository.dart';
import 'package:ia_music/base/storage/database.dart';
import 'package:ia_music/abstract/models/track.dart';
import 'package:ia_music/abstract/models/errors.dart';
import 'package:ia_music/abstract/contracts/fingerprint_port.dart';
import 'package:ia_music/abstract/contracts/lyrics_port.dart';
import 'package:ia_music/abstract/plugin_core/plugin_registry.dart';
import 'package:ia_music/abstract/plugin_core/plugin_runtime.dart';
import 'package:ia_music/base/network/acoustid_client.dart';
import 'package:ia_music/service/capabilities/built_in_plugin.dart';
import 'package:ia_music/service/capabilities/cover_plugin.dart';
import 'package:ia_music/service/capabilities/direct_source.dart';
import 'package:ia_music/service/capabilities/domain_plugins.dart';
import 'package:ia_music/service/capabilities/lrclib_plugin.dart';
import 'package:ia_music/service/capabilities/recognize_plugin.dart';
import 'package:ia_music/service/capabilities/yamnet_plugin.dart';
import 'package:ia_music/service/collect/source_plugins.dart';
import 'package:ia_music/service/enrich/enrichment_service.dart';

Track _track(int id) => Track(
      id: id,
      rootId: 1,
      relPath: 'a.mp3',
      path: '/tmp/a.mp3',
      title: '曲',
      artist: '',
      album: '',
      genre: '',
      durationMs: 200000,
      sizeBytes: 1,
      contentHash: 'h',
      audioFormat: 'mp3',
      trackNo: 0,
      coverPath: null,
      addedAt: DateTime(2026),
    );

void main() {
  group('builtin.direct —— 直链音频提取（source 契约插件）', () {
    late HttpServer server;
    late int deadPort;

    setUp(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(server.close);
      server.listen((req) async {
        await req.response.close(); // HEAD/GET 任意应答 = 主机可达
      });
      final dead = await HttpServer.bind('127.0.0.1', 0);
      deadPort = dead.port;
      await dead.close();
    });

    test('match：裸音频直链认领，页面 URL 不认领', () async {
      final p = DirectSourcePlugin(probeHook: () async => true);
      expect(await p.match('http://x.test/a.mp3'), 'direct');
      expect(await p.match('https://x.test/v/bv1'), isNull);
      expect(await p.match('https://x.test/a.M4A?n=1'), 'direct',
          reason: '扩展名不分大小写，带查询串也算');
    });

    test('resolve：单曲目，id=URL 本体，标题取文件基名；stream 原样透传', () async {
      final p = DirectSourcePlugin(probeHook: () async => true);
      final url = 'http://127.0.0.1:${server.port}/song.mp3';
      final meta = await p.resolve(url);
      expect(meta!['title'], 'song');
      final tracks = (meta['tracks'] as List).cast<Map>();
      expect(tracks, hasLength(1));
      expect(tracks.single['id'], url);

      final stream = await p.stream(url);
      expect(stream!['url'], url);
      expect(stream['ext'], 'mp3');
      expect((stream['headers'] as Map), isEmpty,
          reason: '直链下载无需站点请求头');
    });

    test('健康门：主机可达 → 服务；不可达 → 快速失败 + 30s 内不重探', () async {
      final p = DirectSourcePlugin(probeHook: () async => true);
      final good = 'http://127.0.0.1:${server.port}/a.mp3';
      await p.gateFor(good); // 探活一次 → 可达

      final bad = 'http://127.0.0.1:$deadPort/gone.mp3';
      await expectLater(p.gateFor(bad), throwsA(isA<PluginGateException>()));
      await expectLater(p.gateFor(bad), throwsA(isA<PluginGateException>()));
      expect(p.hostProbes(bad), 1, reason: '未通过结果缓存 30s，不逐次重探');
    });

    test('聚合搜索跳过直链（无站点可搜），登录态如实报未登录', () async {
      final p = DirectSourcePlugin(probeHook: () async => true);
      expect(await p.search('夜曲'), isEmpty);
      expect((await p.authStatus()).loggedIn, isFalse);
      expect(await p.authKind(), 'none');
    });
  });

  group('路由兜底 —— 空注册表也能认领直链', () {
    test('routeUrl：外挂都不认领 → 内置直链源接住；byId 可查', () async {
      final sources = SourcePlugins(_EmptyRegistry(), _NoRuntime());
      final id = await sources.routeUrl('http://x.test/a.flac');
      expect(id, 'direct');
      expect(await sources.byId('direct'), isNotNull,
          reason: '提取管道按 source=direct 查得到契约面');
      expect(await sources.routeUrl('https://x.test/page'), isNull);
    });
  });

  group('健康门纪律 —— 缓存 TTL 与快速短路', () {
    test('health()：通过结果缓存 90s，两次调用只探一次', () async {
      var probes = 0;
      final p = LrclibPlugin(
          port: _NullLyrics(),
          probeHook: () async {
            probes++;
            return true;
          });
      await p.health();
      await p.health();
      expect(probes, 1, reason: '通过 → 90s 内不再重测');
    });

    test('gate()：不健康抛 PluginGateException（报错上抛由调用方收口）', () async {
      final p = YamnetPlugin(port: null, probeHook: () async => false);
      await expectLater(p.gate(), throwsA(isA<PluginGateException>()));
    });
  });

  group('补全管道的内置插件门 —— 不健康快速短路，不硬试', () {
    late IaDatabase db;

    setUp(() {
      db = IaDatabase.connect(NativeDatabase.memory());
      addTearDown(db.close);
    });

    EnrichmentService service(
        {required bool lrclib,
        required bool cover,
        required bool yamnet}) {
      final caps = DomainPlugins(
        recognize: RecognizePlugin(probeHook: () async => true),
        lrclib: LrclibPlugin(port: _CountingLyrics(), probeHook: () async => lrclib),
        cover: CoverPlugin(chain: null, probeHook: () async => cover),
        yamnet: YamnetPlugin(
            port: null,
            resolveModel: () async => 'ready',
            probeHook: () async => yamnet),
      );
      return EnrichmentService(LibraryRepository(db), VectorRepository(db), _NullLyrics(),
          cacheDir: '/tmp/ia_test_caps', capabilities: caps);
    }

    test('lrclib 不健康 → enrichPending (0,0)，歌词端口零调用', () async {
      final port = _CountingLyrics();
      final caps = DomainPlugins(
        recognize: RecognizePlugin(probeHook: () async => true),
        lrclib: LrclibPlugin(port: port, probeHook: () async => false),
        cover: CoverPlugin(chain: null, probeHook: () async => true),
        yamnet: YamnetPlugin(
            port: null,
            resolveModel: () async => 'ready',
            probeHook: () async => true),
      );
      final svc = EnrichmentService(LibraryRepository(db), VectorRepository(db), _NullLyrics(),
          cacheDir: '/tmp/ia_test_caps', capabilities: caps);
      expect(await svc.enrichPending(), (0, 0));
      expect(port.searchCalls, 0, reason: '门在批次级短路，歌词端口不硬试');
    });

    test('cover 不健康 → coverPending (0,0)', () async {
      expect(await service(lrclib: true, cover: false, yamnet: true)
          .coverPending(), (0, 0));
    });

    test('yamnet 不健康 → embedPending (0,0)', () async {
      expect(
          await service(lrclib: true, cover: true, yamnet: false)
              .embedPending(modelId: 'yamnet-1024-v1'),
          (0, 0));
    });
  });

  group('builtin.recognize —— 识别链插件', () {
    test('端口缺失 → identify 恒 null（回退文字链）', () async {
      final p = RecognizePlugin(probeHook: () async => true);
      expect(await p.identify(_track(1)), isNull);
    });

    test('AuthError（key 无效）在插件内收口：置位禁用，后续曲目零指纹触达',
        () async {
      final fp = _AuthErrorFingerprint();
      final p = RecognizePlugin(
          fingerprintPort: fp,
          acoustid: AcoustidClient(apiKey: 'test'),
          probeHook: () async => true);

      expect(await p.identify(_track(1)), isNull, reason: '收口为 null 不炸整曲');
      expect(p.disabled, isTrue);
      expect(fp.calls, 1, reason: '禁用后不再触碰指纹桥');
      expect(await p.identify(_track(2)), isNull);
      expect(fp.calls, 1);
    });
  });
}

class _EmptyRegistry implements PluginRegistry {
  @override
  Future<List<InstalledPlugin>> list() async => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _NoRuntime implements PluginRuntimePort {
  @override
  Future<PluginSession> open(InstalledPlugin plugin) async =>
      throw UnimplementedError();
}

class _NullLyrics implements LyricTextSearchPort {
  @override
  Future<LyricHit?> getByFields(
          {required String title,
          required String artist,
          int? durationMs}) async =>
      null;
  @override
  Future<List<LrcMatch>> searchMatches(String query) async => const [];
}

class _CountingLyrics implements LyricTextSearchPort {
  int searchCalls = 0;
  @override
  Future<LyricHit?> getByFields(
          {required String title,
          required String artist,
          int? durationMs}) async =>
      null;
  @override
  Future<List<LrcMatch>> searchMatches(String query) async {
    searchCalls++;
    return const [];
  }
}

class _AuthErrorFingerprint implements FingerprintPort {
  int calls = 0;
  @override
  Future<AudioFingerprint?> fingerprint(String path,
      {required int durationMs}) async {
    calls++;
    throw AuthError(detail: 'key 无效');
  }
}
