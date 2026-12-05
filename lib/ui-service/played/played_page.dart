/// 常听与历史屏（Hub 屏5）：常听单曲磁贴墙（按播放次数）+ 最近播放单曲磁贴墙。
///
/// 纳入全局 [TileWall] 统一管理（统一样式展示与 Zune 反转/推拉轮转动效），
/// 通过 `editable: false` 禁用编辑交互。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui-base/theme/design_tokens.dart';
import '../../abstract/models/track.dart';
import '../listen/listen_state.dart';
import '../play/playback_state.dart';
import '../shared/actions.dart';
import '../../ui-base/widgets/tile/live_tile.dart';
import '../shared/tile_wall_connected.dart';
import '../shared/search_action.dart';
import '../shared/cover.dart';
import '../../ui-base/ui_kit.dart';

class PlayedPage extends ConsumerWidget {
  const PlayedPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final top = ref.watch(topTracksProvider).value ?? const <TrackPlays>[];
    final recent = ref.watch(recentPlayedTracksProvider);

    return HubPage(
      header: const PageHeader(
        kicker: '回访率最高',
        title: '常听与历史',
        subtitle: '按播放次数排序 · 点封面立即播放',
        trailing: SearchAction(),
      ),
      children: [
        SectionHead(label: '常听', meta: top.isEmpty ? null : '${top.length} 首单曲'),
        const SizedBox(height: IaSpacing.m),
        if (top.isEmpty)
          Text('还没有播放记录——先听几首',
              style: TextStyle(fontSize: 13.5, color: context.ia.textLow))
        else
          TileWall(
            pageId: 'played-top',
            spacing: 14,
            editable: false,
            specs: [
              for (final item in top)
                _trackTileSpec(
                  context,
                  ref,
                  track: item.track,
                  plays: item.plays,
                  meta: '${item.plays} 次',
                  queue: [for (final t in top) t.track],
                ),
            ],
          ),
        const SizedBox(height: IaSpacing.xxl),
        SectionHead(
            label: '最近播放 · History',
            meta: recent.isEmpty ? null : '${recent.length} 首单曲'),
        const SizedBox(height: IaSpacing.m),
        if (recent.isEmpty)
          Text('还没有播放记录',
              style: TextStyle(fontSize: 13.5, color: context.ia.textLow))
        else
          TileWall(
            pageId: 'played-recent',
            spacing: 14,
            editable: false,
            specs: [
              for (final item in recent)
                _trackTileSpec(
                  context,
                  ref,
                  track: item.track,
                  plays: item.plays,
                  queue: [for (final t in recent) t.track],
                ),
            ],
          ),
      ],
    );
  }

  TileSpec _trackTileSpec(
    BuildContext context,
    WidgetRef ref, {
    required Track track,
    required int plays,
    required List<Track> queue,
    String? meta,
  }) {
    final baseColor =
        kWpPalette[track.title.hashCode.abs() % kWpPalette.length].value;
    return TileSpec(
      tileId: 'track-${track.id}',
      defaultColor: baseColor,
      onTap: () => _playFrom(ref, track, queue),
      onLongPress: () => showTrackMenu(context, ref, track),
      covers: [
        (ctx, side, onColor) => _songCoverFace(ctx, track, meta: meta),
      ],
      name: (ctx, side, onColor) =>
          _songInfoFace(ctx, track: track, plays: plays, onColor: onColor),
      infoWide: (ctx, side, onColor) =>
          _songInfoFace(ctx, track: track, plays: plays, onColor: onColor),
      infoTall: (ctx, side, onColor) =>
          _songInfoFace(ctx, track: track, plays: plays, onColor: onColor),
      infoLarge: (ctx, side, onColor) =>
          _songInfoFace(ctx, track: track, plays: plays, onColor: onColor),
    );
  }

  void _playFrom(WidgetRef ref, Track track, List<Track> tracks) {
    ref.read(playbackProvider.notifier).playTrack(track, queue: tracks);
  }
}

/// 封面面：歌曲封面铺底 + 底部半透明信息条（歌名/歌手/常听次数）。
Widget _songCoverFace(BuildContext context, Track track, {String? meta}) {
  return Stack(
    fit: StackFit.expand,
    children: [
      CoverArt(track: track, size: double.infinity),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: Container(
          color: Colors.black.withValues(alpha: 0.58),
          padding: const EdgeInsets.symmetric(
              horizontal: IaSpacing.s, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: Colors.white)),
              Row(
                children: [
                  Expanded(
                    child: Text(track.artistDisplay,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11,
                            color: Colors.white.withValues(alpha: 0.72))),
                  ),
                  if (meta != null) ...[
                    const SizedBox(width: IaSpacing.xs),
                    Text(meta,
                        style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context)
                                .extension<IaPalette>()!
                                .accent)),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

/// 信息面（翻面/轮转露出）：播放次数 + 歌名 + 歌手，跟随磁贴底色与前景色。
Widget _songInfoFace(
  BuildContext context, {
  required Track track,
  required int plays,
  required Color onColor,
}) {
  return Padding(
    padding: const EdgeInsets.all(IaSpacing.m),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$plays 次',
            style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w600,
                color: onColor)),
        const Spacer(),
        Text(track.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 14.5, height: 1.25, color: onColor)),
        const SizedBox(height: IaSpacing.xs),
        Text(track.artistDisplay,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12.5, color: onColor.withValues(alpha: 0.72))),
      ],
    ),
  );
}
