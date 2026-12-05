/// 推理模型记账仓储（abstract 层）。
library;

import '../../base/storage/database.dart';

class ModelRepository {
  ModelRepository(this._db);

  final IaDatabase _db;

  Stream<List<ModelFileRow>> watchAll() => _db.modelDao.watchAll();
}
