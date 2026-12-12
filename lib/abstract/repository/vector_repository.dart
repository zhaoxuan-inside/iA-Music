/// 音频/歌词向量仓储（abstract 层）。
library;

import 'dart:typed_data';

import '../../base/storage/database.dart';
import '../models/track.dart';

class VectorRepository {
  VectorRepository(this._db);

  final IaDatabase _db;

  Future<int> countWithoutVector({required String model}) =>
      _db.vectorDao.countWithoutVector(model: model);

  Future<int> countWithoutLyricVector() =>
      _db.vectorDao.countWithoutLyricVector();

  Future<int> countAliveWithoutVector({required String model}) =>
      _db.vectorDao.countAliveWithoutVector(model: model);

  Future<int> clearVectors({required String kind, String? model}) =>
      _db.vectorDao.clearVectors(kind: kind, model: model);

  Future<List<TrackVectorRow>> allVectors(String model,
          {String kind = 'audio'}) =>
      _db.vectorDao.allVectors(model, kind: kind);

  Stream<Set<int>> watchVectorTrackIds(String model,
          {String kind = 'audio'}) =>
      _db.vectorDao.watchVectorTrackIds(model, kind: kind);

  Future<List<Track>> poolForVector({required String model, int limit = 25}) =>
      _db.vectorDao.poolForVector(model: model, limit: limit);

  Future<List<Track>> poolForLyricVector({int limit = 25}) =>
      _db.vectorDao.poolForLyricVector(limit: limit);

  Future<void> upsertVector({
    required int trackId,
    required String model,
    required int dim,
    required Uint8List vec,
    String kind = 'audio',
  }) =>
      _db.vectorDao.upsertVector(
        trackId: trackId,
        model: model,
        dim: dim,
        vec: vec,
        kind: kind,
      );

  Future<void> bumpVectorAttempts(int trackId) =>
      _db.vectorDao.bumpVectorAttempts(trackId);
}
