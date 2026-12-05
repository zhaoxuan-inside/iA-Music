/// 歌单 providers（v2 中散落在 UI 文件，v3 收拢到状态层）。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../abstract/models/playlist.dart';
import '../../abstract/models/track.dart';

final playlistListProvider = StreamProvider<List<Playlist>>(
    (ref) => ref.watch(playlistRepoProvider).watchPlaylists());

final playlistTracksProvider =
    StreamProvider.family<List<Track>, int>((ref, playlistId) {
  return ref.watch(playlistRepoProvider).watchPlaylistTracks(playlistId);
});

/// 历史去重列表（最近播放页用）。
final recentHistoryProvider = StreamProvider<List<HistoryItem>>(
    (ref) => ref.watch(libraryRepoProvider).watchRecentHistory(limit: 300));
