/// 已接线的业务磁贴墙（ui-service/shared：绑定 tileConfigProvider 持久化）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui-base/widgets/tile/live_tile.dart';
import 'tile_config.dart';

export '../../ui-base/widgets/tile/live_tile.dart'
    hide PureTileWall;

class TileWall extends ConsumerWidget {
  const TileWall({
    required this.pageId,
    required this.specs,
    this.spacing = 8,
    this.unitColumns = 2,
    this.editable = true,
    super.key,
  });

  final String pageId;
  final List<TileSpec> specs;
  final double spacing;
  final int unitColumns;
  final bool editable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(tileConfigProvider).value ?? const {};
    final pageCfg = config[pageId] ?? const {};
    return PureTileWall(
      pageId: pageId,
      specs: specs,
      pageConfig: pageCfg,
      spacing: spacing,
      unitColumns: unitColumns,
      editable: editable,
      onGeometryCommit: (tileId, {int? w, int? h, int? x, int? y}) =>
          setTileConfig(
        ref,
        pageId: pageId,
        tileId: tileId,
        w: w,
        h: h,
        x: x,
        y: y,
      ),
      onColorChanged: (tileId, argb) => setTileConfig(
        ref,
        pageId: pageId,
        tileId: tileId,
        colorArgb: argb,
        clearColor: argb == null,
      ),
    );
  }
}
