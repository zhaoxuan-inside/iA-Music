/// 音频嵌入向量 DAO：1:1 冷数据分表（与 lyrics_meta 同款模式）。
/// 失败记账复用 tracks.enrichAttempts（与元数据补全同款三败出池）。
library;

import 'package:drift/drift.dart';

import '../../../abstract/models/track.dart';
import '../database.dart';
import '../tables.dart';

part 'vector_dao.g.dart';

@DriftAccessor(tables: [TrackVectors, Tracks, LyricsMeta])
class VectorDao extends DatabaseAccessor<IaDatabase> with _$VectorDaoMixin {
  VectorDao(super.db);

  /// 覆盖写（PK=(trackId, kind)，换模型重算即替换旧向量，不混用）。
  /// [kind]：audio = 音频内容向量 / lyrics = 歌词主题向量。
  Future<void> upsertVector({
    required int trackId,
    required String model,
    required int dim,
    required Uint8List vec,
    String kind = 'audio',
  }) {
    return into(trackVectors).insertOnConflictUpdate(
      TrackVectorsCompanion.insert(
        trackId: trackId,
        kind: Value(kind),
        model: model,
        dim: dim,
        vec: vec,
      ),
    );
  }

  Future<TrackVectorRow?> vectorOf(int trackId) =>
      (select(trackVectors)..where((v) => v.trackId.equals(trackId)))
          .getSingleOrNull();

  /// 全量向量（相似检索一次性载入内存索引；按 model+kind 过滤，
  /// 换模型/跨种类不混用）。
  Future<List<TrackVectorRow>> allVectors(String model,
          {String kind = 'audio'}) =>
      (select(trackVectors)
            ..where((v) => v.model.equals(model) & v.kind.equals(kind)))
          .get();

  /// 实时监听某 (model, kind) 已完成向量的 trackId 集合（仅读主键列，零 blob 开销）。
  Stream<Set<int>> watchVectorTrackIds(String model, {String kind = 'audio'}) =>
      (selectOnly(trackVectors)
            ..addColumns([trackVectors.trackId])
            ..where(trackVectors.model.equals(model) &
                trackVectors.kind.equals(kind)))
          .watch()
          .map((rows) => {
                for (final r in rows)
                  if (r.read(trackVectors.trackId) != null)
                    r.read(trackVectors.trackId)!,
              });

  /// 待算池：存活曲目 ∩ 无该 model 向量 ∩ 向量连续失败 <3，最旧优先。
  /// LEFT JOIN 按 (track_id, model) 定位缺口——补全完的曲目也要向量，
  /// 与元数据池（needsMeta）互不约束；失败计数用 tracks.vector_attempts
  /// （与元数据 enrich_attempts 分账，v11 起）。
  Future<List<Track>> poolForVector({required String model, int limit = 25}) async {
    final rows = await customSelect(
      _poolSelect('SELECT t.id AS t_id, t.root_id, t.rel_path, t.path, '
          't.title, t.artist, t.album, t.genre, t.duration_ms, t.size_bytes, '
          't.content_hash, t.audio_format, t.track_no, t.cover_path, '
          't.added_at, t.missing_at',
          tail: 'ORDER BY t.added_at LIMIT ?'),
      variables: [Variable.withString(model), Variable.withInt(limit)],
      readsFrom: {tracks},
    ).get();
    return rows.map(_trackFromRow).toList();
  }

  /// 待算数量（进度条总盘 + 启动恢复守卫）。
  Future<int> countWithoutVector({required String model}) async {
    final row = await customSelect(
      _poolSelect('SELECT COUNT(*) AS cnt'),
      variables: [Variable.withString(model)],
      readsFrom: {tracks},
    ).getSingle();
    return row.data['cnt'] as int? ?? 0;
  }

  /// 存活且无当前模型向量的曲目数（不看失败计数——控制器用它诊断
  /// 「池已耗尽但还有缺口」的诚实中断面）。
  Future<int> countAliveWithoutVector({required String model}) async {
    final row = await customSelect(
      'SELECT COUNT(*) AS cnt FROM tracks t '
      'LEFT JOIN track_vectors v ON v.track_id = t.id '
      "AND v.model = ? AND v.kind = 'audio' "
      'WHERE t.missing_at IS NULL AND v.track_id IS NULL',
      variables: [Variable.withString(model)],
      readsFrom: {tracks},
    ).getSingle();
    return row.data['cnt'] as int? ?? 0;
  }

  // ── 歌词向量池（kind='lyrics'）：有歌词 ∩ 无词向量 ∩ 向量失败 <3 ──

  /// 待算词向量曲目（最旧优先；有词 = lyrics_meta 有真词记账）。
  Future<List<Track>> poolForLyricVector({int limit = 25}) async {
    final rows = await customSelect(
      'SELECT t.id AS t_id, t.root_id, t.rel_path, t.path, '
          't.title, t.artist, t.album, t.genre, t.duration_ms, t.size_bytes, '
          't.content_hash, t.audio_format, t.track_no, t.cover_path, '
          't.added_at, t.missing_at '
          'FROM tracks t JOIN lyrics_meta lm ON lm.track_id = t.id '
          'LEFT JOIN track_vectors v '
          "ON v.track_id = t.id AND v.kind = 'lyrics' "
          'WHERE t.missing_at IS NULL AND v.track_id IS NULL '
          "AND lm.kind IN ('sidecar','embedded','online','pasted') "
          'AND lm.lrc_path IS NOT NULL '
          'AND t.vector_attempts < 3 ORDER BY t.added_at LIMIT ?',
      variables: [Variable.withInt(limit)],
      readsFrom: {tracks, lyricsMeta},
    ).get();
    return rows.map(_trackFromRow).toList();
  }

  /// 待算词向量数量（进度总盘 + 启动恢复守卫）。
  Future<int> countWithoutLyricVector() async {
    final row = await customSelect(
      'SELECT COUNT(*) AS cnt FROM tracks t JOIN lyrics_meta lm '
      'ON lm.track_id = t.id '
      'LEFT JOIN track_vectors v '
      "ON v.track_id = t.id AND v.kind = 'lyrics' "
      'WHERE t.missing_at IS NULL AND v.track_id IS NULL '
      "AND lm.kind IN ('sidecar','embedded','online','pasted') "
      'AND lm.lrc_path IS NOT NULL '
      'AND t.vector_attempts < 3',
      readsFrom: {tracks, lyricsMeta},
    ).getSingle();
    return row.data['cnt'] as int? ?? 0;
  }

  /// 向量轮失败记账（+1；≥3 暂出池）。与元数据 enrich_attempts 分账。
  Future<void> bumpVectorAttempts(int trackId) {
    return customUpdate(
      'UPDATE tracks SET vector_attempts = vector_attempts + 1 WHERE id = ?',
      variables: [Variable.withInt(trackId)],
      updates: {tracks},
    );
  }

  /// 清空一类表征向量（磁贴 × 删除 = 内容级删除；重跑补全即重算）。
  /// [kind]：'audio' = 歌曲表征（按生效模型过滤）/ 'lyrics' = 歌词表征。
  /// 行删除触发 track_vectors 相关流的常规刷新。
  Future<int> clearVectors({required String kind, String? model}) {
    return (delete(trackVectors)..where((v) {
      final kindExp = v.kind.equals(kind);
      final modelExp =
          model == null ? const Constant(true) : v.model.equals(model);
      return kindExp & modelExp;
    })).go();
  }

  /// 池口径唯一收口：存活 ∩ 无该 model 音频向量 ∩ 向量失败 <3。
  String _poolSelect(String projection, {String tail = ''}) =>
      '$projection FROM tracks t LEFT JOIN track_vectors v '
      "ON v.track_id = t.id AND v.model = ? AND v.kind = 'audio' "
      'WHERE t.missing_at IS NULL AND v.track_id IS NULL '
      'AND t.vector_attempts < 3 $tail';

  Track _trackFromRow(QueryRow r) => Track(
        id: r.read<int>('t_id'),
        rootId: r.read<int>('root_id'),
        relPath: r.read<String>('rel_path'),
        path: r.read<String>('path'),
        title: r.read<String>('title'),
        artist: r.read<String>('artist'),
        album: r.read<String>('album'),
        genre: r.read<String>('genre'),
        durationMs: r.read<int>('duration_ms'),
        sizeBytes: r.read<int>('size_bytes'),
        contentHash: r.read<String>('content_hash'),
        audioFormat: r.read<String>('audio_format'),
        trackNo: r.read<int>('track_no'),
        coverPath: r.readNullable<String>('cover_path'),
        addedAt: r.read<DateTime>('added_at'),
        needsMeta: false,
        enrichedAt: null,
        missing: r.readNullable<DateTime>('missing_at') != null,
      );
}
