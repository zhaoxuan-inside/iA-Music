/// 歌单与收藏仓储（abstract 层）。
library;

import '../../base/storage/database.dart';
import '../models/playlist.dart';
import '../models/track.dart';

class PlaylistRepository {
  PlaylistRepository(this._db);

  final IaDatabase _db;

  Stream<Set<int>> watchFavoriteTrackIds() =>
      _db.playlistDao.watchFavoriteTrackIds();

  Stream<List<Playlist>> watchPlaylists() => _db.playlistDao.watchPlaylists();

  Stream<List<Track>> watchPlaylistTracks(int playlistId) =>
      _db.playlistDao.watchPlaylistTracks(playlistId);

  Future<List<Track>> favoritesTracks() => _db.playlistDao.favoritesTracks();

  Future<bool> isFavorite(int trackId) => _db.playlistDao.isFavorite(trackId);

  Future<void> setFavorite(int trackId, bool fav) =>
      _db.playlistDao.setFavorite(trackId, fav);

  Future<int> createPlaylist(String name) =>
      _db.playlistDao.createPlaylist(name);

  Future<void> renamePlaylist(int id, String name) =>
      _db.playlistDao.renamePlaylist(id, name);

  Future<void> deletePlaylist(int id) => _db.playlistDao.deletePlaylist(id);

  Future<void> setPlaylistCover(int id, String? path) =>
      _db.playlistDao.setPlaylistCover(id, path);

  Future<void> addTrack(int playlistId, int trackId) =>
      _db.playlistDao.addTrack(playlistId, trackId);

  Future<void> removeTrack(int playlistId, int trackId) =>
      _db.playlistDao.removeTrack(playlistId, trackId);

  Future<void> decrementPending(int playlistId) =>
      _db.playlistDao.decrementPending(playlistId);
}
