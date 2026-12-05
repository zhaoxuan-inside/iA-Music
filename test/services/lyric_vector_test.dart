/// 歌词向量验收：引擎纯函数 + DAO kind 分表 + 补全轮接线 + 电台取材。
///
/// * 引擎：确定性（跨进程同全文恒同向量）、L2 归一化、同词域相近、
///   无关文本远离、时间轴剥离不进特征；
/// * DAO：audio/lyrics 两类并存同曲、按 kind 过滤、词向量池口径；
/// * 补全：lyricVectorPending 从 lrc 文件算入账；文件缺失记账出池；
/// * 电台：歌词相似取材 top-K 与种子排除。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/config/embedding_config.dart';
import 'package:ia_music/base/storage/database.dart';
import 'package:ia_music/abstract/contracts/lyrics_port.dart';
import 'package:ia_music/service/capabilities/cover_plugin.dart';
import 'package:ia_music/service/capabilities/domain_plugins.dart';
import 'package:ia_music/service/capabilities/lrclib_plugin.dart';
import 'package:ia_music/service/capabilities/recognize_plugin.dart';
import 'package:ia_music/service/capabilities/yamnet_plugin.dart';
import 'package:ia_music/service/enrich/enrichment_service.dart';
import 'package:ia_music/abstract/media/lyric_vector.dart';
import 'package:ia_music/abstract/repository/library_repository.dart';
import 'package:ia_music/abstract/repository/playlist_repository.dart';
import 'package:ia_music/abstract/repository/vector_repository.dart';
import 'package:ia_music/ui-service/listen/listen_state.dart';

const _loveLrc = '''
[00:12.00]想留在你的心里面
[00:16.50]告别过去的那些时间
[00:21.00]爱到深处才相见
''';

const _rainLrc = '''
[00:10.00]雨水打湿我的脸
[00:14.00]思念漫过整个雨夜
[00:20.00]心中的爱无法搁浅
''';

const _jazzLrc = '''
Blue note in the midnight bar
Saxophone plays a slow tune
Smoke and city lights
''';

Uint8List _vecBytes(List<double> values) {
  final f = Float32List.fromList(values);
  return Uint8List.sublistView(f);
}

void main() {
  group('词向量引擎（纯函数）', () {
    test('确定性：同全文跨调用恒同向量（FNV-1a 稳定哈希）', () {
      final a = lyricEmbedding(_loveLrc);
      final b = lyricEmbedding(_loveLrc);
      for (var i = 0; i < a.length; i++) {
        expect(a[i], b[i]);
      }
    });

    test('维度与 L2 归一化', () {
      final v = lyricEmbedding(_loveLrc);
      expect(v.length, kLyricEmbeddingDim);
      var norm = 0.0;
      for (final x in v) {
        norm += x * x;
      }
      expect(norm, closeTo(1.0, 1e-6));
    });

    test('同词域相近、无关文本远离；时间轴剥除不进特征', () {
      double dot(List<double> a, List<double> b) {
        var s = 0.0;
        for (var i = 0; i < a.length; i++) {
          s += a[i] * b[i];
        }
        return s;
      }

      final love = lyricEmbedding(_loveLrc);
      final love2 = lyricEmbedding('[00:12.30]想留在你的心里面\n[00:17.10]告别过去的那些时间\n[00:21.00]爱到深处才相见');
      final rain = lyricEmbedding(_rainLrc);
      final jazz = lyricEmbedding(_jazzLrc);
      final empty = lyricEmbedding('[00:00.00]');

      // 同词域（重录/改时间轴）≈ 全同
      expect(dot(love, love2), closeTo(1.0, 0.05));
      // 中文情爱主题彼此高于跨语种爵士
      expect(dot(love, rain), greaterThan(dot(love, jazz)));
      // 无词（纯时间轴）= 零向量
      for (final x in empty) {
        expect(x, 0.0);
      }
      // 纯时间轴剥离：时间数字不进任何桶
      expect(lyricTokens('[01:23.45]'), isEmpty);
    });
  });

  group('DAO kind 分表 + 词向量池', () {
    late IaDatabase db;
    late int trackId;

    setUp(() async {
      db = IaDatabase.connect(NativeDatabase.memory());
      addTearDown(db.close);
      final root = await db.libraryDao.addRoot('/tmp/ia_lyric_vec');
      await db.libraryDao.upsertScannedBatch([
        _row(root, '/tmp/ia_lyric_vec/a.mp3', 'a.mp3', '曲A'),
      ]);
      final all = await db.libraryDao.getTracks();
      trackId = all.single.id;
      // 挂歌词（真词记账，lrc 文件后续按用例落盘）
      final lrc = File('/tmp/ia_lyric_vec/a.lrc');
      lrc.parent.createSync(recursive: true);
      lrc.writeAsStringSync(_loveLrc);
      await db.lyricsDao.upsert(
        trackId,
        LyricsMetaCompanion.insert(
          trackId: Value(trackId),
          kind: const Value('online'),
          lrcPath: Value(lrc.path),
        ),
      );
    });

    test('同曲两类向量并存；allVectors 按 model+kind 过滤', () async {
      await db.vectorDao.upsertVector(
          trackId: trackId,
          model: kEmbeddingModel,
          dim: 2,
          vec: _vecBytes([1, 0]));
      await db.vectorDao.upsertVector(
          trackId: trackId,
          model: kLyricVectorModel,
          dim: 2,
          vec: _vecBytes([0, 1]),
          kind: 'lyrics');

      final audio =
          await db.vectorDao.allVectors(kEmbeddingModel, kind: 'audio');
      final lyrics =
          await db.vectorDao.allVectors(kLyricVectorModel, kind: 'lyrics');
      expect(audio.single.kind, 'audio');
      expect(lyrics.single.kind, 'lyrics');
      expect(audio.single.trackId, trackId);
      expect(lyrics.single.trackId, trackId);
    });

    test('词向量池：有词无向量在池；算完出池；无词/向量失败≥3不在池', () async {
      expect(await db.vectorDao.countWithoutLyricVector(), 1);
      expect((await db.vectorDao.poolForLyricVector()).single.id, trackId);

      // 算完（直接入账）→ 出池
      await db.vectorDao.upsertVector(
          trackId: trackId,
          model: kLyricVectorModel,
          dim: 2,
          vec: _vecBytes([1, 0]),
          kind: 'lyrics');
      expect(await db.vectorDao.countWithoutLyricVector(), 0);

      // 向量失败 ≥3 → 出池（不再空转）
      for (var i = 0; i < 3; i++) {
        await db.vectorDao.bumpVectorAttempts(trackId);
      }
      expect(await db.vectorDao.countWithoutLyricVector(), 0);
    });
  });

  group('词向量轮接线 + 歌词相似电台', () {
    late IaDatabase db;
    late Directory dir;
    late int idLove;
    late int idRain;

    setUp(() async {
      db = IaDatabase.connect(NativeDatabase.memory());
      addTearDown(db.close);
      dir = Directory.systemTemp.createTempSync('ia_lyric_radio');
      addTearDown(() => dir.deleteSync(recursive: true));
      final root = await db.libraryDao.addRoot(dir.path);
      await db.libraryDao.upsertScannedBatch([
        _row(root, '${dir.path}/love.mp3', 'love.mp3', '情歌'),
        _row(root, '${dir.path}/rain.mp3', 'rain.mp3', '雨歌'),
        _row(root, '${dir.path}/jazz.mp3', 'jazz.mp3', '爵士'),
      ]);
      final all = await db.libraryDao.getTracks();
      idLove = all.firstWhere((t) => t.title == '情歌').id;
      idRain = all.firstWhere((t) => t.title == '雨歌').id;
      final idJazz = all.firstWhere((t) => t.title == '爵士').id;

      Future<void> hangLyrics(int id, String lrc) async {
        final f = File('${dir.path}/$id.lrc')..writeAsStringSync(lrc);
        await db.lyricsDao.upsert(
            id,
            LyricsMetaCompanion.insert(
              trackId: Value(id),
              kind: const Value('online'),
              lrcPath: Value(f.path),
            ));
      }

      await hangLyrics(idLove, _loveLrc);
      await hangLyrics(idRain, _rainLrc);
      await hangLyrics(idJazz, _jazzLrc);
    });

    test('lyricVectorPending：一轮算完入账（kind=lyrics），计数清零', () async {
      final svc = EnrichmentService(LibraryRepository(db), VectorRepository(db), _NullLyrics(),
          cacheDir: dir.path, capabilities: _alwaysHealthyCaps());
      final (ok, done) = await svc.lyricVectorPending();
      expect((ok, done), (3, 3));
      expect(await db.vectorDao.countWithoutLyricVector(), 0);
      final rows =
          await db.vectorDao.allVectors(kLyricVectorModel, kind: 'lyrics');
      expect(rows, hasLength(3));
      expect(rows.first.dim, kLyricEmbeddingDim);
      expect(rows.every((r) => r.kind == 'lyrics'), isTrue);
    });

    test('歌词相似电台：同词域第一，跨语种靠后；种子排除', () async {
      final svc = EnrichmentService(LibraryRepository(db), VectorRepository(db), _NullLyrics(),
          cacheDir: dir.path, capabilities: _alwaysHealthyCaps());
      await svc.lyricVectorPending();

      final lib = ListenLibrary(
          LibraryRepository(db), PlaylistRepository(db), VectorRepository(db));
      final near = await lib.lyricsSimilarTo(idLove);
      expect(near.first.title, '雨歌', reason: '中文情爱词域最近');
      expect(near.map((t) => t.title), isNot(contains('情歌')),
          reason: '种子自身排除');
      expect(near, hasLength(2), reason: '全库 3 曲去种子余 2');
    });

    test('歌词文件缺失：记账出池不炸轮（软失败进日志面）', () async {
      // 删掉雨歌的 lrc → 该曲 lyricVectorPending 失败记账
      final softs = <String>[];
      final svc = EnrichmentService(LibraryRepository(db), VectorRepository(db), _NullLyrics(),
          cacheDir: dir.path, capabilities: _alwaysHealthyCaps());
      // 雨/爵士的 lrc 删除（love 保留）
      File('${dir.path}/$idRain.lrc').deleteSync();
      final (ok, _) = await svc.lyricVectorPending(
          onSoftError: (s, e) => softs.add(s));
      expect(ok, 2, reason: '缺失曲失败不阻断其余');
      expect(softs, isNotEmpty);
    });
  });
}

/// 恒健康内置插件兜底（宿主侧纯计算轮不依赖端口/模型）。
DomainPlugins _alwaysHealthyCaps() {
  Future<bool> healthy() async => true;
  return DomainPlugins(
    recognize: RecognizePlugin(probeHook: healthy),
    lrclib: LrclibPlugin(port: _NullLyrics(), probeHook: healthy),
    cover: CoverPlugin(chain: null, probeHook: healthy),
    yamnet: YamnetPlugin(
        port: null, resolveModel: () async => 'ready', probeHook: healthy),
  );
}

class _NullLyrics implements LyricTextSearchPort {
  @override
  Future<LyricHit?> getByFields(
      {required String title,
      required String artist,
      int? durationMs}) async {
    return null;
  }

  @override
  Future<List<LrcMatch>> searchMatches(String query) async => const [];
}

TrackUpsert _row(int rootId, String path, String rel, String title) =>
    TrackUpsert(
      rootId: rootId,
      relPath: rel,
      path: path,
      title: title,
      artist: 'A',
      album: 'L',
      genre: '',
      needsMeta: false,
      trackNo: 0,
      durationMs: 1000,
      sizeBytes: 1,
      contentHash: 'h-$title',
      audioFormat: 'mp3',
    );
