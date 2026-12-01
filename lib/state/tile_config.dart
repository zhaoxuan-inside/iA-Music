/// 全局磁贴配置：三档尺寸（小/宽/大）+ 定住（不自动翻转）+ 自定义底色。
/// 持久化于 settings KV（`tiles.v1` JSON）：pageId → tileId → 显式项；
/// 未落盘的项回退页面默认——用户显式改过才写 KV，升级改默认不冲掉旧数据。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';

/// 磁贴三档尺寸：小正方形（1×1）、长方形（2×1）、大正方形（2×2）。
enum TileSize { small, wide, large }

/// 单磁贴的显式配置项（null = 未改过，回退页面默认）。
class TileItemConfig {
  const TileItemConfig({this.size, this.colorArgb, this.pinned});

  factory TileItemConfig.fromJson(Map<String, dynamic> j) => TileItemConfig(
        size: j['s'] == null
            ? null
            : TileSize.values[(j['s'] as num).clamp(0, 2).toInt()],
        colorArgb: j['c'] as int?,
        pinned: j['p'] as bool?,
      );

  final TileSize? size;
  final int? colorArgb;
  final bool? pinned;

  Map<String, dynamic> toJson() => {
        if (size != null) 's': size!.index,
        if (colorArgb != null) 'c': colorArgb,
        if (pinned != null) 'p': pinned,
      };
}

/// pageId → tileId → 显式配置（provider 直接消费形状）。
typedef TileConfigMap = Map<String, Map<String, TileItemConfig>>;

const String _kTileConfigKey = 'tiles.v1';

/// 全局磁贴配置（settings KV 单源；编辑操作落 KV 后 invalidate 即全墙生效）。
final tileConfigProvider = FutureProvider<TileConfigMap>((ref) async {
  final settings = ref.watch(settingsServiceProvider);
  final raw = await settings.getString(_kTileConfigKey);
  if (raw == null || raw.isEmpty) {
    return const {};
  }
  try {
    final rawMap = jsonDecode(raw) as Map<String, dynamic>;
    return {
      for (final e in rawMap.entries)
        e.key: {
          for (final t in (e.value as Map<String, dynamic>).entries)
            t.key: TileItemConfig.fromJson(t.value as Map<String, dynamic>),
        },
    };
  } on FormatException {
    return const {};
  }
});

/// 写入单磁贴配置项（null 值 = 清除该项回退默认；其余项保留）。
/// WidgetRef：编辑操作都从 UI 发起（磁贴墙/色板/角柄）。
Future<void> setTileConfig(
  WidgetRef ref, {
  required String pageId,
  required String tileId,
  TileSize? size,
  int? colorArgb,
  bool? pinned,
}) async {
  final settings = ref.watch(settingsServiceProvider);
  final map = Map<String, Map<String, TileItemConfig>>.from(
      await ref.read(tileConfigProvider.future));
  final page =
      Map<String, TileItemConfig>.from(map[pageId] ?? const {});
  final old = page[tileId] ?? const TileItemConfig();
  final merged = TileItemConfig(
    size: size ?? old.size,
    colorArgb: colorArgb ?? old.colorArgb,
    pinned: pinned ?? old.pinned,
  );
  if (size == null && colorArgb == null && pinned == null) {
    page.remove(tileId); // 全清 → 回退页面默认
  } else {
    page[tileId] = merged;
  }
  if (page.isEmpty) {
    map.remove(pageId);
  } else {
    map[pageId] = page;
  }
  final raw = jsonEncode({
    for (final e in map.entries)
      e.key: {for (final t in e.value.entries) t.key: t.value.toJson()},
  });
  await settings.setString(_kTileConfigKey, raw);
  ref.invalidate(tileConfigProvider);
}
