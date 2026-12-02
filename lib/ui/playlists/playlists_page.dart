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

import '../../app/theme/design_tokens.dart';
import '../../domain/entities/playlist.dart';
import '../../state/playlist_providers.dart';
import '../../state/tile_config.dart';
import '../components/kit/live_tile.dart';
import '../detail/detail_page.dart';
import '../shared/ui_kit.dart';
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
        // 全局磁贴框架：三档尺寸可编辑（长按 3s 进编辑）、双面翻转可
        // 定住、底色可自定义。歌单墙 unit=半宽（2 列）；歌单量小，
        // TileWall 整体 eager build 可接受（HubSliverPage 骨架保留）。
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                edge.left, IaSpacing.xl, edge.right, 140),
            child: TileWall(
              pageId: 'playlists',
              unitColumns: 2,
              spacing: 14,
              specs: [
                TileSpec(
                  tileId: 'new',
                        defaultSize: TileSize.small,
                        defaultColor: IaColors.canvas,
                        defaultPinned: true,
                        onTap: () =>
                            createPlaylistDialog(context, ref),
                        cover: (ctx, side, onColor, size) => Stack(
                          children: [
                            Container(
                              decoration: BoxDecoration(
                                  border: Border.all(
                                      color: IaColors.hairlineStrong)),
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
                                      color: IaColors.textHi)),
                            ),
                          ],
                        ),
                      ),
                      for (final p in pls)
                        TileSpec(
                          tileId: 'playlist-${p.id}',
                          defaultSize: TileSize.small,
                          defaultColor: IaColors.canvas,
                          // 有封面 = 双面轮换；无封面 = 常显字块（信息面）
                          defaultPinned: !_hasCover(p),
                          onTap: () => Navigator.of(context).push(
                              zuneRoute<void>(
                                  builder: (_) => DetailPage(
                                      type: DetailType.playlist,
                                      id: p.id.toString()))),
                          onLongPress: () =>
                              _playlistMenu(context, ref, p),
                          cover: (ctx, side, onColor, size) =>
                              _letterFace(ctx, p, side, onColor),
                          name: (ctx, side, onColor, size) =>
                              _detailFace(ctx, p, side, onColor),
                          // 长/大档：封面图（若有）+ 名称 + 曲数 + 提取
                          // 进度——三份数据绑定，大磁贴用足面积。
                          infoWide: (ctx, side, onColor) =>
                              _coverDataFace(ctx, p, side, onColor),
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
    ]);
  }

  bool _hasCover(Playlist p) =>
      p.coverPath != null && File(p.coverPath!).existsSync();

  /// 字块面（无封面的信息面/有封面的翻面背面）：首字水印 + 底部名称与
  /// 计数；pend 亮 accent 左缘。水印用底色前景 12%——自定义底色也可读。
  Widget _letterFace(BuildContext ctx, Playlist p, double side, Color onColor) {
    final pend = p.pendingCount;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
              color: pend > 0
                  ? Theme.of(ctx).extension<IaPalette>()!.accent
                  : IaColors.hairlineStrong,
              width: pend > 0 ? 2 : 1),
          top: BorderSide(color: IaColors.hairline),
          right: BorderSide(color: IaColors.hairline),
          bottom: BorderSide(color: IaColors.hairline),
        ),
      ),
      padding: const EdgeInsets.all(IaSpacing.l),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -2,
            top: -14,
            child: Text(
              p.name.isEmpty ? '♪' : p.name[0],
              style: TextStyle(
                  fontSize: side > 260 ? 110 : 64,
                  height: 1,
                  fontWeight: IaType.light,
                  color: onColor.withValues(alpha: 0.12)),
            ),
          ),
          Align(
            alignment: Alignment.bottomLeft,
            child: Text(p.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: side > 260 ? 26 : 20,
                    height: 1.25,
                    fontWeight: IaType.light,
                    color: onColor)),
          ),
        ],
      ),
    );
  }

  /// 数据面（有封面磁贴的翻面背面）：同一数据的另一种视图——大字曲数
  /// + 提取中进度线。歌单名小字置顶锚定身份。
  Widget _detailFace(BuildContext ctx, Playlist p, double side, Color onColor) {
    final pend = p.pendingCount;
    final total = p.trackCount;
    final frac = total <= 0 ? 0.0 : (pend / total).clamp(0.0, 1.0);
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
    {bool large = false}) {
  final accent = Theme.of(ctx).extension<IaPalette>()!.accent;
  final pend = p.pendingCount;
  final total = p.trackCount;
  final frac = total <= 0 ? 0.0 : (pend / total).clamp(0.0, 1.0);
  final hasCover = p.coverPath != null && File(p.coverPath!).existsSync();
  return Container(
    decoration: BoxDecoration(
      image: hasCover
          ? DecorationImage(
              image: FileImage(File(p.coverPath!)), fit: BoxFit.cover)
          : null,
      color: hasCover ? null : IaColors.raise,
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 名称与数字压一块半透明深底，封面亮暗都可读
        Container(
          width: double.infinity,
          color: Colors.black.withValues(alpha: 0.55),
          padding: const EdgeInsets.all(IaSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: large ? 18 : 14,
                      fontWeight: IaType.semibold,
                      color: Colors.white)),
              const SizedBox(height: IaSpacing.xs),
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: '${total == 0 && pend > 0 ? '' : total}',
                      style: TextStyle(
                          fontSize: large ? 22 : 16,
                          fontWeight: IaType.light,
                          color: Colors.white,
                          fontFeatures: const [
                            FontFeature.tabularFigures()
                          ])),
                  TextSpan(
                      text: ' 首曲目',
                      style: TextStyle(
                          fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.7))),
                ]),
              ),
              if (pend > 0) ...[
                const SizedBox(height: IaSpacing.xs),
                Text('提取中 · $pend',
                    style: TextStyle(fontSize: 11, color: accent)),
                const SizedBox(height: IaSpacing.xs),
                Container(
                  height: 2,
                  color: Colors.white24,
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
