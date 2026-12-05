/// 随心听取材与向量近邻检索策略（service 层：纯 Dart，不依赖 Riverpod/UI）。
library;

import 'dart:typed_data';

import '../../abstract/models/track.dart';
import '../../abstract/repository/library_repository.dart';
import '../../abstract/repository/playlist_repository.dart';
import '../../abstract/repository/vector_repository.dart';
import '../../app/config/embedding_config.dart';

/// 听法取材与浏览查询的真实数据门面（UI 只调方法，不触库）。
class ListenLibrary {
  ListenLibrary(
    this._library,
    this._playlists,
    this._vectors, {
    this.activeModelId,
  });

  final LibraryRepository _library;
  final PlaylistRepository _playlists;
  final VectorRepository _vectors;

  /// 当前生效嵌入模型解析（手动更换后相似电台自动跟随新模型池）。
  final Future<String> Function()? activeModelId;

  /// 随缘听歌取材：全库可用曲目。
  Future<List<Track>> all() => _library.availableTracks();

  /// 喜欢电台取材：收藏夹曲目快照。
  Future<List<Track>> favorites() => _playlists.favoritesTracks();

  /// 常听电台取材：播放次数 Top12 单曲（单曲粒度，专辑缺失不折叠）。
  Future<List<Track>> top() async {
    final tops = await _library.getTopTracks(limit: 12);
    return [for (final t in tops) t.track];
  }

  /// 最近添加取材：按 addedAt 倒序的全部曲目。
  Future<List<Track>> recent() =>
      _library.getTracks(sort: TrackSort.recentAdded);

  /// 历史回放取材：去重后的历史曲目序列（最新在前，不打乱）。
  Future<List<Track>> history() async {
    final items = await _library.recentHistory(limit: 100);
    final seen = <int>{};
    return [for (final h in items) if (seen.add(h.track.id)) h.track];
  }

  /// 声音相似电台取材：种子曲的声学近邻（余弦 top-K）。
  Future<List<Track>> similarTo(int trackId, {int limit = 24}) async {
    final mid = await (activeModelId?.call() ?? Future.value(kEmbeddingModel));
    return _nearestBy(trackId, mid,
        kind: 'audio', dim: kEmbeddingDim, limit: limit);
  }

  /// 歌词相似电台取材：种子曲的词域近邻（kind='lyrics' 余弦 top-K）。
  Future<List<Track>> lyricsSimilarTo(int trackId, {int limit = 24}) =>
      _nearestBy(trackId, kLyricVectorModel,
          kind: 'lyrics', dim: kLyricEmbeddingDim, limit: limit);

  /// 余弦 top-K 检索公共体（与 vector_state.dart 共享相似计算）。
  Future<List<Track>> _nearestBy(int trackId, String model,
      {required String kind, required int dim, int limit = 24}) async {
    final rows = await _vectors.allVectors(model, kind: kind);
    final vecs = <int, Float32List>{};
    for (final r in rows) {
      if (r.dim != dim) {
        continue;
      }
      vecs[r.trackId] = Float32List.sublistView(r.vec);
    }
    final ids = _topK(trackId, vecs, limit: limit);
    final tracks = <Track>[];
    for (final id in ids) {
      final t = await _library.trackById(id);
      if (t != null && !t.missing) {
        tracks.add(t);
      }
    }
    return tracks;
  }

  static List<int> _topK(
    int seedTrackId,
    Map<int, Float32List> vectors, {
    int limit = 24,
  }) {
    final seed = vectors[seedTrackId];
    if (seed == null) {
      return const [];
    }
    final scored = <(int id, double score)>[];
    for (final entry in vectors.entries) {
      if (entry.key == seedTrackId || entry.value.length != seed.length) {
        continue;
      }
      var dot = 0.0;
      for (var i = 0; i < seed.length; i++) {
        dot += seed[i] * entry.value[i];
      }
      scored.add((entry.key, dot));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final item in scored.take(limit)) item.$1];
  }
}
