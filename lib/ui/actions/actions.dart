/// 库动作与长按上下文菜单（喜欢/加歌单/插播/声音相似/查看详情/删除）。
/// 跨域动作编排层——页面跳转一律走 routing（本层禁 import 页面文件）。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme/design_tokens.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/track.dart';
import '../../state/library_providers.dart';
// 引用面收口：只经 providers 取 DAO 实例，不 import data 层类型
import '../../state/listen_providers.dart';
import '../../state/playback_controller.dart';
import '../routing/app_routes.dart' show DetailType, openDetail, openTrackEdit;
import '../shared/ui_kit.dart';
import './radio_starter.dart';

/// 曲库/歌单域的轻动作集合（UI 只触达 state 层）。
final dbActionsProvider = Provider<DbActions>(DbActions.new);

class DbActions {
  DbActions(this._ref);

  final Ref _ref;

  Future<void> setFavorite(int trackId, bool fav) =>
      _ref.read(dbProvider).playlistDao.setFavorite(trackId, fav);

  Future<bool> isFavorite(int trackId) =>
      _ref.read(dbProvider).playlistDao.isFavorite(trackId);

  Future<List<Playlist>> playlists() =>
      _ref.read(dbProvider).playlistDao.watchPlaylists().first;

  Future<void> addToPlaylist(int playlistId, int trackId) =>
      _ref.read(dbProvider).playlistDao.addTrack(playlistId, trackId);

  Future<void> playNext(Track t) =>
      _ref.read(playbackProvider.notifier).playNext(t);

  /// 删除一首歌（终局动作）：删音频文件 + 清库内全部数据（FTS / 歌单
  /// 条目（含喜欢）/ 播放历史 / 歌词元数据 / 封面缓存 / 嵌入向量 / 主行）。
  /// 与扫描发现的文件消失（标缺失保守保留、重扫复活）分道——用户主动
  /// 删除即清账，不留灰行。
  /// 返回 false = 音频文件删不掉（占用/权限）：整体放弃**不动库**——
  /// 先清库再留文件，重扫会以新行复活而使用数据已丢，两头都坏。
  Future<bool> deleteTrack(Track t) async {
    if (t.path.isNotEmpty) {
      final f = File(t.path);
      if (await f.exists()) {
        try {
          await f.delete();
        } on Object {
          return false;
        }
      }
    }
    final db = _ref.read(dbProvider);
    final dirs = await _ref.watch(cacheDirsProvider.future);
    // 封面：只清应用缓存封面（cover_<id>.jpg）；音乐目录里的同名图是
    // 用户自有文件，永不触碰（封面链决议 §3 的记账来源）。
    final cover = t.coverPath;
    if (cover != null && cover.isNotEmpty) {
      await _deleteOwnedFile(cover, dirs.covers);
    }
    // 歌词：应用写的 .lrc（在线/粘贴经 sidecar 同名写入或 lyrics 缓存
    // 兜底）随歌清除；用户的自有 sidecar（kind=sidecar）不动。
    final meta = await db.lyricsDao.metaOf(t.id);
    final lrc = meta?.lrcPath;
    if (lrc != null && lrc.isNotEmpty) {
      final kind = meta?.kind ?? 'none';
      await _deleteOwnedFile(lrc, dirs.lyrics,
          own: kind == 'online' || kind == 'pasted');
    }
    await db.libraryDao.purgeTrack(t.id);
    return true;
  }

  /// 只删归属应用沙箱缓存目录的文件；[own] 额外放行应用生成的同名件
  /// （音乐目录里的 .lrc sidecar）。删不掉不阻断主流程——残留件无库内
  /// 引用，只是孤儿文件。
  Future<void> _deleteOwnedFile(String path, String dir,
      {bool own = false}) async {
    if (!path.startsWith('$dir${Platform.pathSeparator}') && !own) {
      return;
    }
    try {
      final f = File(path);
      if (await f.exists()) {
        await f.delete();
      }
    } on Object {
      // 文件占用/权限：留孤儿文件，不做二次处置
    }
  }
}

/// 歌曲长按菜单（WP 式）：插播 / 喜欢 / 加到歌单 / 查看专辑。
Future<void> showTrackMenu(
    BuildContext context, WidgetRef ref, Track track) async {
  final actions = ref.read(dbActionsProvider);
  final fav = await actions.isFavorite(track.id);
  if (!context.mounted) {
    return;
  }
  await showWpMenu(context, title: track.title, items: [
    ('插播：下一首播放', () => actions.playNext(track)),
    (
      fav ? '取消喜欢 ♥' : '喜欢 ♥',
      () async {
        await actions.setFavorite(track.id, !fav);
        if (context.mounted) {
          showWpToast(context,
              title: '喜欢',
              message: fav ? '已取消喜欢：${track.title}' : '已喜欢：${track.title}');
        }
      },
    ),
    (
      '加到歌单…',
      () async {
        final pls = await actions.playlists();
        if (!context.mounted) {
          return;
        }
        await showWpMenu(context,
            title: '加到歌单',
            items: [
              for (final p in pls)
                (
                  p.name,
                  () async {
                    await actions.addToPlaylist(p.id, track.id);
                    if (context.mounted) {
                      showWpToast(context,
                          title: '歌单', message: '已加到「${p.name}」');
                    }
                  },
                ),
            ]);
      },
    ),
    (
      '声音相似电台 ♪',
      () => startRadio(ref, context,
          strategyById(ref.read(listenStrategiesProvider), kListenStrategySimilar),
          ctx: ListenContext(seedTrackId: track.id),
          toastTitle: '声音相似电台',
          toastMessage: '以「${track.title}」的声学画像取材'),
    ),
    (
      '歌词相似电台 ♪',
      () => startRadio(ref, context,
          strategyById(
              ref.read(listenStrategiesProvider), kListenStrategyLyrics),
          ctx: ListenContext(seedTrackId: track.id),
          toastTitle: '歌词相似电台',
          toastMessage: '以「${track.title}」的歌词词域取材'),
    ),
    (
      '编辑歌曲信息…',
      () => openTrackEdit(context, track),
    ),
    (
      '查看专辑',
      () => openDetail(context, DetailType.album, albumKey(track.album)),
    ),
    ('删除此歌…', () => _confirmDeleteTrack(context, ref, track)),
  ]);
}

/// 删除确认（破坏性动作）：明确提示「连同音频文件一并删除」。
Future<void> _confirmDeleteTrack(
    BuildContext context, WidgetRef ref, Track track) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: IaColors.panel,
      shape: const RoundedRectangleBorder(),
      title: Text(
        '删除「${track.title}」？',
        style: TextStyle(
            fontSize: 20, fontWeight: IaType.light, color: IaColors.textHi),
      ),
      content: Text(
        '将删除音频文件，并同步清除库内数据（歌单条目、播放记录、喜欢、歌词、封面、向量）。此操作不可恢复。',
        style: TextStyle(fontSize: 14.5, height: 1.5, color: IaColors.textMid),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text('取消', style: TextStyle(color: IaColors.textLow)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text('删除',
              style: TextStyle(
                  color: Theme.of(ctx).extension<IaPalette>()!.accent)),
        ),
      ],
    ),
  );
  if (ok != true) {
    return;
  }
  final deleted = await ref.read(dbActionsProvider).deleteTrack(track);
  if (context.mounted) {
    showWpToast(context,
        title: '曲库',
        message: deleted
            ? '已删除「${track.title}」'
            : '删除失败：文件被占用或无权限');
  }
}
