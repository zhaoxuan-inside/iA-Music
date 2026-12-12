/// 歌单屏（Hub 屏4）：新建磁贴 + 两列歌单磁贴（封面/详情自动轮换）。
///
/// 建单走首位「新建歌单」磁贴；有封面的磁贴按活磁贴节奏自动翻面
/// （正面封面 / 背面歌名与首数，wp_motion FlipTile），无封面磁贴常显
/// 字块（本就是详情面，不翻）。页头不再计数（n 个歌单 · x 首），
/// 拉取入口与搜索按钮已移除——找歌走曲库屏搜索。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../../abstract/models/playlist.dart';
import 'playlist_state.dart';
import '../../ui-base/widgets/tile/live_tile.dart';
import '../shared/tile_wall_connected.dart';
import '../detail/detail_page.dart';
import '../../ui-base/ui_kit.dart';
import 'playlist_edit.dart';

class PlaylistsPage extends ConsumerWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pls = ref.watch(playlistListProvider).value ?? const <Playlist>[];
    final edge = edgeInsets(context);

    return HubSliverPage(
      header: const PageHeader(kicker: '亲手整理的', title: '歌单'),
      slivers: [
        // 全局磁贴框架（v2 自由格点）：长按 3s 进编辑——自由缩放（角/边
        // 拖拽格点吸附）/ 拖磁贴换位 / 右上 ×=删除歌单；多封面轮转
        // （字块面 ↔ 封面图）+ 数据面按周期换出。
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                edge.left, IaSpacing.xl, edge.right, 140),
            child: TileWall(
              pageId: 'playlists',
              spacing: 14,
              specs: [
                TileSpec(
                  tileId: 'new',
                  defaultColor: context.ia.canvas,
                  onTap: () => createPlaylistDialog(context, ref),
                  covers: [
                    (ctx, side, onColor) => Stack(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                              border: Border.all(
                                  color: context.ia.hairlineStrong)),
                          alignment: Alignment.center,
                          child: Icon(Icons.add,
                              size: side > 120 ? 34 : 26,
                              color: Theme.of(ctx)
                                  .extension<IaPalette>()!
                                  .accent),
                        ),
                        Positioned(
                          left: IaSpacing.m,
                          bottom: IaSpacing.m,
                          child: Text('新建歌单',
                              style: TextStyle(
                                  fontSize: side > 120 ? 14 : 12,
                                  color: context.ia.textHi)),
                        ),
                      ],
                    ),
                  ],
                ),
                for (final p in pls)
                  TileSpec(
                    tileId: 'playlist-${p.id}',
                    defaultColor:
                        kWpPalette[p.name.hashCode.abs() % kWpPalette.length]
                            .value,
                    onTap: () => Navigator.of(context).push(
                        zuneRoute<void>(
                            builder: (_) => DetailPage(
                                type: DetailType.playlist,
                                id: p.id.toString()))),
                    onLongPress: () => _playlistMenu(context, ref, p),
                    // ×=删除歌单（歌单条目关系一并清；音频文件不动）
                    onDelete: p.isSystem
                        ? null
                        : () => _confirmDeletePlaylist(context, ref, p),
                    // 已设置封面图时优先展示封面图（替换默认字块面）；未设置时展示默认字块面。
                    covers: [
                      if (_hasCover(p))
                        (ctx, side, onColor) => _coverImageFace(ctx, p)
                      else
                        (ctx, side, onColor) =>
                            _letterFace(ctx, p, side, onColor),
                    ],
                    // 数据面按形状带：小=名称+曲数；宽/竖=各自数据视图；
                    // 大=封面铺底 + 名称/曲数/提取进度。
                    name: (ctx, side, onColor) =>
                        _detailFace(ctx, p, side, onColor),
                    infoWide: (ctx, side, onColor) =>
                        _coverDataFace(ctx, p, side, onColor),
                    infoTall: (ctx, side, onColor) =>
                        _coverDataFace(ctx, p, side, onColor, tall: true),
                    infoLarge: (ctx, side, onColor) =>
                        _coverDataFace(ctx, p, side, onColor, large: true),
                  ),
              ],
            ),
          ),
        ),
              if (pls.isEmpty)
                const SliverToBoxAdapter(
                  child: EmptyState(
                      title: '还没有歌单',
                      subtitle: '点「新建歌单」磁贴创建，或长按歌曲选「加到歌单」'),
                ),
      ],
    );
  }

  void _playlistMenu(BuildContext context, WidgetRef ref, Playlist p) {
    showWpMenu(context, title: p.name, items: [
      (
        '打开歌单',
        () => Navigator.of(context).push(zuneRoute<void>(
            builder: (_) => DetailPage(
                type: DetailType.playlist, id: p.id.toString()))),
      ),
      if (!p.isSystem)
        (
          '重命名歌单',
          () => renamePlaylistDialog(context, ref, p),
        ),
      (
        '设置歌单封面',
        () => pickPlaylistCover(context, ref, p),
      ),
      if (_hasCover(p))
        (
          '恢复默认封面',
          () => clearPlaylistCover(context, ref, p),
        ),
    ]);
  }

  bool _hasCover(Playlist p) =>
      p.coverPath != null && File(p.coverPath!).existsSync();

  /// 歌单矢量图标：按歌单内核含义选简洁扁平图标（禁用 Unicode/Emoji）。
  IconData _playlistGlyph(String name) {
    final g = name.toLowerCase();
    if (g.contains('喜欢') || g.contains('fav') || g.contains('love')) {
      return Icons.favorite_outline;
    }
    if (g.contains('最近') || g.contains('历史') || g.contains('recent')) {
      return Icons.history;
    }
    if (g.contains('夜') || g.contains('night') || g.contains('chill') || g.contains('眠')) {
      return Icons.dark_mode_outlined;
    }
    if (g.contains('电台') || g.contains('radio')) {
      return Icons.radio_outlined;
    }
    return Icons.queue_music;
  }

  /// 字块面（默认封面）：纯饱和色 + 扁平矢量图标；
  /// 身份色按歌单名哈希取 WP 色板；pend 亮 accent 左缘。
  Widget _letterFace(BuildContext ctx, Playlist p, double side, Color onColor) {
    final pend = p.pendingCount;
    final color =
        kWpPalette[p.name.hashCode.abs() % kWpPalette.length].value;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
              color: pend > 0
                  ? Theme.of(ctx).extension<IaPalette>()!.accent
                  : Colors.transparent,
              width: pend > 0 ? 3 : 0),
        ),
      ),
      child: TileCoverFace(
        title: p.name,
        color: color,
        glyph: _playlistGlyph(p.name),
        showWatermark: false,
      ),
    );
  }

  /// 封面图面（多封面轮转之一）：用户设置的歌单封面整面铺底。
  Widget _coverImageFace(BuildContext context, Playlist p) => Container(
        decoration: BoxDecoration(
          image: p.coverPath != null
              ? DecorationImage(
                  image: FileImage(File(p.coverPath!)), fit: BoxFit.cover)
              : null,
          color: context.ia.raise,
        ),
      );

  /// 编辑态 ×：删除歌单确认（歌单条目关系一并清；音频文件不动）。
  Future<void> _confirmDeletePlaylist(
      BuildContext context, WidgetRef ref, Playlist p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.ia.panel,
        shape: const RoundedRectangleBorder(),
        title: Text('删除歌单「${p.name}」？',
            style: TextStyle(
                fontSize: 19,
                fontWeight: IaType.light,
                color: context.ia.textHi)),
        content: Text('歌单内的歌曲与文件不受影响，仅移除歌单本身。',
            style: TextStyle(
                fontSize: 14.5, height: 1.5, color: context.ia.textMid)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: context.ia.textLow)),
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
    await ref.read(playlistRepoProvider).deletePlaylist(p.id);
    if (context.mounted) {
      showWpToast(context, title: '歌单', message: '已删除「${p.name}」');
    }
  }

  /// 数据面（数据面换出）：同一数据的另一种视图——大字曲数
  /// + 提取中进度线。歌单名小字置顶锚定身份。side 自适应：
  /// 4 列小单元走紧凑排。
  Widget _detailFace(BuildContext ctx, Playlist p, double side, Color onColor) {
    final pend = p.pendingCount;
    final total = p.trackCount;
    final frac = total <= 0 ? 0.0 : (pend / total).clamp(0.0, 1.0);
    final big = side > 120;
    if (!big) {
      return Container(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: IaType.semibold,
                    color: onColor.withValues(alpha: 0.85))),
            const SizedBox(height: 2),
            Text('$total 首',
                style: TextStyle(
                    fontSize: 15,
                    height: 1.1,
                    fontWeight: IaType.light,
                    color: onColor,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            if (pend > 0)
              Text('提取中 · $pend',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 9.5,
                      color: Theme.of(ctx).extension<IaPalette>()!.accent)),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.all(IaSpacing.l),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: IaType.semibold,
                  color: onColor.withValues(alpha: 0.85))),
          const SizedBox(height: IaSpacing.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${p.trackCount}',
                  style: TextStyle(
                      fontSize: side > 260 ? 56 : 40,
                      height: 1,
                      fontWeight: IaType.light,
                      color: onColor,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              const SizedBox(width: IaSpacing.xs),
              Text(' 首',
                  style: TextStyle(
                      fontSize: 12.5,
                      color: onColor.withValues(alpha: 0.7))),
            ],
          ),
          const SizedBox(height: IaSpacing.s),
          if (pend > 0) ...[
            Text('提取中 · $pend',
                style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(ctx).extension<IaPalette>()!.accent)),
            const SizedBox(height: IaSpacing.xs),
            Container(
              height: 2,
              color: onColor.withValues(alpha: 0.18),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: frac,
                child: Container(
                    color:
                        Theme.of(ctx).extension<IaPalette>()!.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 长/大档数据面：封面图（存在时整面铺底）+ 底部名称/曲数/提取进度。
/// 无封面回退数据视图（与 _detailFace 同构，字号按档位升）。
Widget _coverDataFace(BuildContext ctx, Playlist p, double side, Color onColor,
    {bool large = false, bool tall = false}) {
  final accent = Theme.of(ctx).extension<IaPalette>()!.accent;
  final pend = p.pendingCount;
  final total = p.trackCount;
  final frac = total <= 0 ? 0.0 : (pend / total).clamp(0.0, 1.0);
  final hasCover = p.coverPath != null && File(p.coverPath!).existsSync();
  final fg = hasCover ? Colors.white : onColor;
  final fgSub = hasCover
      ? Colors.white.withValues(alpha: 0.7)
      : onColor.withValues(alpha: 0.75);
  return Container(
    decoration: hasCover
        ? BoxDecoration(
            image: DecorationImage(
                image: FileImage(File(p.coverPath!)), fit: BoxFit.cover),
          )
        : null,
    child: Column(
      mainAxisAlignment:
          tall && !hasCover ? MainAxisAlignment.center : MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 有封面图时压半透明深底保证可读；无封面图直接用磁贴底色 + 跟随前景色
        Container(
          width: double.infinity,
          color: hasCover ? Colors.black.withValues(alpha: 0.55) : null,
          padding: const EdgeInsets.all(IaSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.name,
                  maxLines: tall ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: large ? 18 : (tall ? 15 : 14),
                      fontWeight: IaType.semibold,
                      color: fg)),
              const SizedBox(height: IaSpacing.xs),
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: '${total == 0 && pend > 0 ? '' : total}',
                      style: TextStyle(
                          fontSize: large ? 22 : (tall ? 28 : 16),
                          fontWeight: IaType.light,
                          color: fg,
                          fontFeatures: const [
                            FontFeature.tabularFigures()
                          ])),
                  TextSpan(
                      text: ' 首曲目',
                      style: TextStyle(fontSize: 11, color: fgSub)),
                ]),
              ),
              if (pend > 0) ...[
                const SizedBox(height: IaSpacing.xs),
                Text('提取中 · $pend',
                    style: TextStyle(fontSize: 11, color: accent)),
                const SizedBox(height: IaSpacing.xs),
                Container(
                  height: 2,
                  color: fg.withValues(alpha: 0.24),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: frac,
                    child: Container(color: accent),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}
