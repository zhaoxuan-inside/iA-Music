/// 曲库与历史仓储（abstract 层：封装 base/storage 的 DAO，切断上层直调 IaDatabase）。
library;

import 'package:drift/drift.dart' show Value;

import '../../base/storage/database.dart';
import '../models/track.dart';

export '../../base/storage/database.dart'
    show
        CollectStatusCol,
        CollectTaskRow,
        HistoryItem,
        ModelFileRow,
        RepositoryRoot,
        ScannedExisting,
        TrackUpsert;

class LibraryRepository {
  LibraryRepository(this._db);

  final IaDatabase _db;

  Stream<List<Track>> watchTracks({required TrackSort sort}) =>
      _db.libraryDao.watchTracks(sort: sort);

  Stream<List<AlbumGroup>> watchAlbums() => _db.libraryDao.watchAlbums();

  Stream<List<ArtistGroup>> watchArtists() => _db.libraryDao.watchArtists();

  Stream<List<Track>> watchAlbumTracks(String albumNorm) =>
      _db.libraryDao.watchAlbumTracks(albumNorm);

  Stream<List<Track>> watchArtistTracks(String artistNorm) =>
      _db.libraryDao.watchArtistTracks(artistNorm);

  Future<Track?> albumFirstTrack(String albumNorm) =>
      _db.libraryDao.albumFirstTrack(albumNorm);

  Stream<int> watchAvailableCount() => _db.libraryDao.watchAvailableCount();

  Stream<List<RepositoryRoot>> watchRoots() => _db.libraryDao.watchRoots();

  Future<List<RepositoryRoot>> allRoots() => _db.libraryDao.allRoots();

  Future<int> addRoot(String path) => _db.libraryDao.addRoot(path);

  Future<void> removeRoot(int rootId) => _db.libraryDao.removeRoot(rootId);

  Stream<List<GenreGroup>> watchGenres() => _db.libraryDao.watchGenres();

  Stream<List<AlbumGroup>> watchGenreAlbums(String genre) =>
      _db.libraryDao.watchGenreAlbums(genre);

  Stream<List<TrackPlays>> watchTopTracks({int limit = 12}) =>
      _db.libraryDao.watchTopTracks(limit: limit);

  Stream<List<Track>> watchSearchResults(String query) =>
      _db.libraryDao.watchSearchResults(query);

  Future<Track?> trackById(int id) => _db.libraryDao.trackById(id);

  Future<Track?> trackByPath(String path) async {
    final rows = await _db.libraryDao.tracksByPaths([path]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<List<Track>> tracksByPaths(List<String> paths) =>
      _db.libraryDao.tracksByPaths(paths);

  Future<List<Track>> coverPending({int limit = 25}) =>
      _db.libraryDao.coverPending(limit: limit);

  Future<List<Track>> needsEnrichment({int limit = 25}) =>
      _db.libraryDao.needsEnrichment(limit: limit);

  Future<void> applyEnrichment({
    required int id,
    required String title,
    required String artist,
    String? album,
    int? trackNo,
  }) =>
      _db.libraryDao.applyEnrichment(
        id: id,
        title: title,
        artist: artist,
        album: album,
        trackNo: trackNo,
      );

  Future<void> bumpEnrichAttempts(int id) =>
      _db.libraryDao.bumpEnrichAttempts(id);

  Future<List<ScannedExisting>> existingForRoot(int rootId) =>
      _db.libraryDao.existingForRoot(rootId);

  Future<void> upsertScannedBatch(List<TrackUpsert> batch) =>
      _db.libraryDao.upsertScannedBatch(batch);

  Future<void> markMissing(List<int> ids) => _db.libraryDao.markMissing(ids);

  Future<void> revive(List<int> ids) => _db.libraryDao.revive(ids);

  Future<void> recordHistory(int trackId, {required bool completed}) =>
      _db.historyDao.record(trackId, completed: completed);

  Future<void> pruneHistory({int keep = 2000}) =>
      _db.historyDao.prune(keep: keep);

  Future<void> upsertLyricsMeta({
    required int trackId,
    String? lrcPath,
    required String kind,
    bool edited = false,
  }) =>
      _db.lyricsDao.upsert(
        trackId,
        LyricsMetaCompanion(
          lrcPath: lrcPath == null ? const Value.absent() : Value(lrcPath),
          kind: Value(kind),
          edited: Value(edited),
        ),
      );

  Future<List<Track>> availableTracks() => _db.libraryDao.availableTracks();

  Future<List<TrackPlays>> getTopTracks({int limit = 12}) =>
      _db.libraryDao.getTopTracks(limit: limit);

  Future<List<Track>> getTracks({required TrackSort sort}) =>
      _db.libraryDao.getTracks(sort: sort);

  Future<void> updateCover(int trackId, String coverPath) =>
      _db.libraryDao.updateCover(trackId, coverPath);

  Future<void> editTrackMeta({
    required int id,
    required String title,
    required String artist,
    required String album,
    required String genre,
    required int trackNo,
  }) =>
      _db.libraryDao.editTrackMeta(
        id: id,
        title: title,
        artist: artist,
        album: album,
        genre: genre,
        trackNo: trackNo,
      );

  Future<void> purgeTrack(int trackId) => _db.libraryDao.purgeTrack(trackId);

  Future<void> resetForRetry() => _db.libraryDao.resetForRetry();

  Future<int> countNeedsEnrichment() => _db.libraryDao.countNeedsEnrichment();

  Future<int> countWithoutCover() => _db.libraryDao.countWithoutCover();

  Stream<List<EnrichStage>> watchEnrichStages({required String embeddingModel}) =>
      _db.libraryDao.watchEnrichStages(embeddingModel: embeddingModel);

  Stream<List<HistoryItem>> watchRecentHistory({int limit = 100}) =>
      _db.historyDao.watchRecent(limit: limit);

  Future<List<HistoryItem>> recentHistory({int limit = 100}) =>
      _db.historyDao.recent(limit: limit);

  Future<LyricsMetaRow?> lyricsMetaOf(int trackId) =>
      _db.lyricsDao.metaOf(trackId);

  Stream<Set<int>> watchTrackIdsWithLyrics() =>
      _db.lyricsDao.watchTrackIdsWithLyrics();
}
