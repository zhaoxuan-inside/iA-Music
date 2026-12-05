/// 纯磁贴几何与形状带值对象（ui-base 层，零状态管理依赖）。
library;

/// 磁贴形状带（数据面按带取内容）：小=1×1 · 宽=横≥2 纵<2 · 竖=横<2 纵≥2 · 大=横纵≥2。
enum TileBand { small, wide, tall, large }

TileBand bandOf(int w, int h) {
  if (w >= 2 && h >= 2) return TileBand.large;
  if (w >= 2) return TileBand.wide;
  if (h >= 2) return TileBand.tall;
  return TileBand.small;
}

/// 单磁贴的显式配置项（null = 未改过，回退页面默认）。
class TileItemConfig {
  const TileItemConfig(
      {this.w, this.h, this.x, this.y, this.colorArgb, this.hidden = false});

  factory TileItemConfig.fromJson(Map<String, dynamic> j) => TileItemConfig(
        w: j['w'] == null ? null : (j['w'] as num).toInt(),
        h: j['h'] == null ? null : (j['h'] as num).toInt(),
        x: j['x'] == null ? null : (j['x'] as num).toInt(),
        y: j['y'] == null ? null : (j['y'] as num).toInt(),
        colorArgb: j['c'] as int?,
        hidden: j['hidden'] == true,
      );

  final int? w;
  final int? h;

  /// 锚点坐标（unit 格左上角；null = 未定位，首排贪心落位）。
  final int? x;
  final int? y;
  final int? colorArgb;

  /// 是否从当前磁贴墙隐藏（可在页面「添加」磁贴恢复）。
  final bool hidden;

  Map<String, dynamic> toJson() => {
        if (w != null) 'w': w,
        if (h != null) 'h': h,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
        if (colorArgb != null) 'c': colorArgb,
        if (hidden) 'hidden': true,
      };
}
