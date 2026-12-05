/// 音频/歌词向量仓储（abstract 层）。
library;

import '../../base/storage/database.dart';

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
}
