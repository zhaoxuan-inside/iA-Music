/// 磁贴自由格点排布与缩放计算（ui-base/widgets/tile）。
library;

import 'dart:math' as math;

import 'tile_types.dart';

/// 单磁贴的排布形状（打包输入：显式配置 ∪ 页面默认）。
class TileShape {
  const TileShape(this.tileId, this.w, this.h, this.ax, this.ay);
  final String tileId;
  final int w;
  final int h;

  /// 锚点坐标（unit 格左上角；null = 未定位）。
  final int? ax;
  final int? ay;
}

/// 单磁贴的排布结果。
class TilePlacement {
  const TilePlacement(this.index, this.tileId, this.x, this.y, this.w, this.h);
  final int index;
  final String tileId;
  final int x;
  final int y;
  final int w;
  final int h;
}

/// 贪心排布：**锚点优先**（有效且空则落锚点），其余按规格顺序行优先
/// 首个放得下的位置（不跳格）——顺序即排版语言，缩放/换位后自然回流。
/// [priorityTileId] 非空时优先落位该磁贴，确保拖拽中的磁贴始终抢占目标格。
List<TilePlacement> packTiles(List<TileShape> shapes, int columns,
    {String? priorityTileId}) {
  final occupied = <int, Set<int>>{}; // row → cols
  bool fits(int row, int col, int w, int h) {
    if (col < 0 || row < 0 || w > columns) {
      return false;
    }
    for (var r = row; r < row + h; r++) {
      for (var c = col; c < col + w; c++) {
        if (c >= columns) {
          return false;
        }
        if (occupied[r]?.contains(c) ?? false) {
          return false;
        }
      }
    }
    return true;
  }

  void occupy(int row, int col, int w, int h) {
    for (var r = row; r < row + h; r++) {
      occupied
          .putIfAbsent(r, () => <int>{})
          .addAll({for (var c = col; c < col + w; c++) c});
    }
  }

  final placed = <String, TilePlacement>{};
  TilePlacement place(TileShape s, int x, int y) {
    occupy(y, x, s.w, s.h);
    final p = TilePlacement(placed.length, s.tileId, x, y, s.w, s.h);
    placed[s.tileId] = p;
    return p;
  }

  final ordered = priorityTileId == null
      ? shapes
      : [
          for (final s in shapes)
            if (s.tileId == priorityTileId) s,
          for (final s in shapes)
            if (s.tileId != priorityTileId) s,
        ];

  for (final s in ordered) {
    // 锚点优先：坐标有效且整块放得下 → 直落（换位/缩放的磁贴保持在手）
    if (s.ax != null &&
        s.ay != null &&
        fits(s.ay!, s.ax!, s.w, s.h)) {
      place(s, s.ax!, s.ay!);
      continue;
    }
    var row = 0;
    var done = false;
    while (!done) {
      for (var col = 0; col <= columns - s.w; col++) {
        if (fits(row, col, s.w, s.h)) {
          place(s, col, row);
          done = true;
          break;
        }
      }
      if (!done) {
        row++;
      }
    }
  }

  // 重力上浮（只消悬空、不改用户排序）：按用户规格顺序推进，每个磁贴
  // 最多上浮到「排在它前面的磁贴所在最大行号 minY」——既消除悬空与空行，
  // 又绝不让后面的磁贴跳到前面磁贴的上方。
  void unoccupy(int row, int col, int w, int h) {
    for (var r = row; r < row + h; r++) {
      for (var c = col; c < col + w; c++) {
        occupied[r]?.remove(c);
      }
    }
  }

  final byOrder = placed.values.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  var minY = 0;
  for (final p in byOrder) {
    if (p.tileId == priorityTileId) {
      if (p.y > minY) minY = p.y;
      continue;
    }
    unoccupy(p.y, p.x, p.w, p.h);
    var ny = p.y;
    while (ny > minY && fits(ny - 1, p.x, p.w, p.h)) {
      ny--;
    }
    occupy(ny, p.x, p.w, p.h);
    if (ny != p.y) {
      placed[p.tileId] =
          TilePlacement(p.index, p.tileId, p.x, ny, p.w, p.h);
    }
    if (ny > minY) {
      minY = ny;
    }
  }

  // 输出保持输入顺序（ FeatherIn 槽位与轮转封顶按墙内顺序）
  return [
    for (final s in shapes) placed[s.tileId]!,
  ];
}

/// 量化回面积不变式形状（w/h ∈ {1,2}，带方向滞回：缩只需内拖 0.35 格，扩只需外拖 0.35 格）。
TileItemConfig resizeFromGrip({
  required TileItemConfig start,
  required String grip,
  required double dx,
  required double dy,
  required double unit,
  required int columns,
}) {
  var w = start.w!;
  var h = start.h!;
  var x = start.x ?? 0;
  var y = start.y ?? 0;
  int q2(double px, int startDim) => startDim >= 2
      ? ((px / unit) <= 1.65 ? 1 : 2)
      : ((px / unit) >= 1.35 ? 2 : 1);
  switch (grip) {
    case 'cornerBR':
      w = q2(start.w! * unit + dx, start.w!);
      h = q2(start.h! * unit + dy, start.h!);
    case 'cornerTL':
      w = q2(start.w! * unit - dx, start.w!);
      h = q2(start.h! * unit - dy, start.h!);
      x += start.w! - w;
      y += start.h! - h;
    case 'cornerTR':
      w = q2(start.w! * unit + dx, start.w!);
      h = q2(start.h! * unit - dy, start.h!);
      y += start.h! - h;
    case 'cornerBL':
      w = q2(start.w! * unit - dx, start.w!);
      h = q2(start.h! * unit + dy, start.h!);
      x += start.w! - w;
    case 'rightEdge':
      w = q2(start.w! * unit + dx, start.w!);
    case 'leftEdge':
      w = q2(start.w! * unit - dx, start.w!);
      x += start.w! - w;
    case 'bottomEdge':
      h = q2(start.h! * unit + dy, start.h!);
    case 'topEdge':
      h = q2(start.h! * unit - dy, start.h!);
      y += start.h! - h;
  }
  x = x.clamp(0, columns - w);
  y = math.max(0, y);
  return TileItemConfig(w: w, h: h, x: x, y: y, colorArgb: start.colorArgb);
}
