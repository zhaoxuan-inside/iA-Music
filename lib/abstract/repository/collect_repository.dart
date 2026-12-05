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

  Future<List<CollectTaskRow>> pendingOrRunning() =>
      _db.collectDao.pendingOrRunning();

  Future<int> requeueRunning() => _db.collectDao.requeueRunning();

  Future<void> setProgress(int id, int progress) =>
      _db.collectDao.setProgress(id, progress);

  Future<void> setStatus(int id, CollectStatusCol status,
          {String? filePath, String? errorText}) =>
      _db.collectDao.setStatus(id, status,
          filePath: filePath, errorText: errorText);

  Future<void> retarget(int id,
          {required String url, required String title, required String artist}) =>
      _db.collectDao.retarget(id, url: url, title: title, artist: artist);

  Future<int> retryFailed() => _db.collectDao.retryFailed();

  Future<void> resumeTask(int id) => _db.collectDao.resumeTask(id);

  Future<void> pauseTask(int id) => _db.collectDao.pauseTask(id);

  Future<void> deleteTask(int id) => _db.collectDao.deleteTask(id);

  Future<int> clearFinished() => _db.collectDao.clearFinished();
}
