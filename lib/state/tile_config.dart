/// 全局磁贴配置 v2：自由格点（w×h + 锚点坐标）+ 自定义底色。
/// 持久化于 settings KV（`tiles.v2` JSON）：pageId → tileId → 显式项；
/// 未落盘的项回退页面默认。v1（三档枚举 size）首次读取时内存合成迁移：
/// 小=1×1 / 长=2×1 / 大=2×2，坐标不迁移（首排贪心落位）；pinned 定住
/// 废弃（换面引擎接管，×=删除磁贴取代定住钮）。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';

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

/// pageId → tileId → 显式配置（provider 直接消费形状）。
typedef TileConfigMap = Map<String, Map<String, TileItemConfig>>;

const String _kTileConfigKeyV2 = 'tiles.v2';
const String _kTileConfigKeyV1 = 'tiles.v1';

/// 全局磁贴配置（settings KV 单源；编辑操作落 KV 后 invalidate 即全墙生效）。
/// v1（三档枚举）首次读取时内存合成迁移，不回写——首次几何编辑落 v2 即接管。
final tileConfigProvider = FutureProvider<TileConfigMap>((ref) async {
  final settings = ref.watch(settingsServiceProvider);
  final v2 = await settings.getString(_kTileConfigKeyV2);
  if (v2 != null && v2.isNotEmpty) {
    return _parseV2(v2);
  }
  final v1 = await settings.getString(_kTileConfigKeyV1);
  if (v1 == null || v1.isEmpty) {
    return const {};
  }
  try {
    final raw = jsonDecode(v1) as Map<String, dynamic>;
    final out = <String, Map<String, TileItemConfig>>{};
    for (final e in raw.entries) {
      out[e.key] = {
        for (final t in (e.value as Map<String, dynamic>).entries)
          t.key: _migrateV1(t.value as Map<String, dynamic>),
      };
    }
    return out;
  } on FormatException {
    return const {};
  }
});

TileConfigMap _parseV2(String raw) {  final rawMap = jsonDecode(raw) as Map<String, dynamic>;
  return {
    for (final e in rawMap.entries)
      e.key: {
        for (final t in (e.value as Map<String, dynamic>).entries)
          t.key: TileItemConfig.fromJson(t.value as Map<String, dynamic>),
      },
  };
}

/// v1 → v2：小=1×1 / 长=2×1 / 大=2×2；pinned 废弃；底色保留。
TileItemConfig _migrateV1(Map<String, dynamic> j) {
  final s = j['s'] == null ? 0 : (j['s'] as num).clamp(0, 2).toInt();
  const wh = [(1, 1), (2, 1), (2, 2)];
  return TileItemConfig(w: wh[s].$1, h: wh[s].$2, colorArgb: j['c'] as int?);
}

/// 写入单磁贴配置项（null 值 = 清除该项回退默认；其余项保留）。
/// WidgetRef：编辑操作都从 UI 发起（磁贴墙/色板/几何拖拽）。
Future<void> setTileConfig(
  WidgetRef ref, {
  required String pageId,
  required String tileId,
  int? w,
  int? h,
  int? x,
  int? y,
  int? colorArgb,
  bool? hidden,
}) async {
  final settings = ref.watch(settingsServiceProvider);
  final map = Map<String, Map<String, TileItemConfig>>.from(
      await ref.read(tileConfigProvider.future));
  final page = Map<String, TileItemConfig>.from(map[pageId] ?? const {});
  final old = page[tileId] ?? const TileItemConfig();
  final merged = TileItemConfig(
    w: w ?? old.w,
    h: h ?? old.h,
    x: x ?? old.x,
    y: y ?? old.y,
    colorArgb: colorArgb ?? old.colorArgb,
    hidden: hidden ?? old.hidden,
  );
  page[tileId] = merged;
  map[pageId] = page;
  final raw = jsonEncode({
    for (final e in map.entries)
      e.key: {for (final t in e.value.entries) t.key: t.value.toJson()},
  });
  await settings.setString(_kTileConfigKeyV2, raw);
  ref.invalidate(tileConfigProvider);
}
