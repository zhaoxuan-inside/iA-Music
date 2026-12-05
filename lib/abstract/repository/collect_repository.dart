/// 提取任务队列仓储（abstract 层）。
library;

import '../../base/storage/database.dart';

class CollectRepository {
  CollectRepository(this._db);

  final IaDatabase _db;

  Stream<List<CollectTaskRow>> watchAll() => _db.collectDao.watchAll();

  Future<CollectTaskRow?> taskById(int id) => _db.collectDao.taskById(id);

  Future<int> enqueue(
    String source,
    String url, {
    String title = '',
    String artist = '',
    int? playlistId,
  }) =>
      _db.collectDao.enqueue(
        source,
        url,
        title: title,
        artist: artist,
        playlistId: playlistId,
      );

  Future<int> retryFailed() => _db.collectDao.retryFailed();

  Future<void> resumeTask(int id) => _db.collectDao.resumeTask(id);

  Future<void> pauseTask(int id) => _db.collectDao.pauseTask(id);

  Future<void> deleteTask(int id) => _db.collectDao.deleteTask(id);

  Future<int> clearFinished() => _db.collectDao.clearFinished();
}
