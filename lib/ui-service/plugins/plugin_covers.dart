/// 插件封面设计——每插件一版手作封面（纯色底 + 主图形 + 字符水印），
/// **按外观模式成对定妆**：暗态降饱和（黑底不刺眼）、白天原色（白底不闷）。
///
/// 插件是外来件，封面按其品牌/内容气质定妆，**独立于主题色**：B 站粉、
/// YouTube 红、Audius 紫、LibriVox 青绿……一眼认源。未知 id 无设计稿，
/// 回退为框架底色 + 能力图形（调用方处理）。
/// 用户在磁贴编辑里自定义过底色 → 命中 [pluginCoverCustomOverride]，
/// 封面让位为素面（尊重用户选择）。
library;

import 'package:flutter/material.dart';

import '../../ui-base/theme/design_tokens.dart';
import '../../ui-base/widgets/tile/live_tile.dart';

/// 单插件封面设计稿（暗/白天两态成对）。
class PluginCoverDesign {
  const PluginCoverDesign({
    required this.dark,
    required this.light,
    required this.glyph,
    required this.watermark,
  });

  /// 暗态稿：deep = 渐变顶（更酽），base = 渐变底。
  final (Color deep, Color base) dark;

  /// 白天稿：整体提亮一档的同族色。
  final (Color deep, Color base) light;

  final IconData glyph;

  /// 水印字母（右下角，低透明度大字）。
  final String watermark;

  (Color deep, Color base) get forMode =>
      IaColors.mode == IaBrightness.light ? light : dark;
}

const Map<String, PluginCoverDesign> _designs = {
  'bilibili': PluginCoverDesign(
      dark: (Color(0xFFD94E7E), Color(0xFFFB7299)),
      light: (Color(0xFFFB7299), Color(0xFFFFA3C1)),
      glyph: Icons.smart_display,
      watermark: 'b'),
  'youtube': PluginCoverDesign(
      dark: (Color(0xFFB3140D), Color(0xFFE62117)),
      light: (Color(0xFFE62117), Color(0xFFFF665C)),
      glyph: Icons.smart_display,
      watermark: 'y'),
  'jamendo': PluginCoverDesign(
      dark: (Color(0xFFE64A19), Color(0xFFFF7043)),
      light: (Color(0xFFFF7043), Color(0xFFFF9E7D)),
      glyph: Icons.music_note,
      watermark: 'j'),
  'audius': PluginCoverDesign(
      dark: (Color(0xFF7C3AED), Color(0xFF9C4DFF)),
      light: (Color(0xFF9C4DFF), Color(0xFFBF8AFF)),
      glyph: Icons.headphones,
      watermark: 'a'),
  'internetarchive': PluginCoverDesign(
      dark: (Color(0xFF37474F), Color(0xFF546E7A)),
      light: (Color(0xFF546E7A), Color(0xFF8FA6B0)),
      glyph: Icons.account_balance,
      watermark: 'i'),
  'librivox': PluginCoverDesign(
      dark: (Color(0xFF00695C), Color(0xFF00897B)),
      light: (Color(0xFF00897B), Color(0xFF4DB6AC)),
      glyph: Icons.auto_stories,
      watermark: 'l'),
  'podcast': PluginCoverDesign(
      dark: (Color(0xFF5E35B1), Color(0xFF7E57C2)),
      light: (Color(0xFF7E57C2), Color(0xFFB39DDB)),
      glyph: Icons.podcasts,
      watermark: 'p'),
  'subsonic': PluginCoverDesign(
      dark: (Color(0xFF1E7A46), Color(0xFF2FA360)),
      light: (Color(0xFF2FA360), Color(0xFF6FCF9B)),
      glyph: Icons.library_music,
      watermark: 's'),
  'demo': PluginCoverDesign(
      dark: (Color(0xFF607D8B), Color(0xFF90A4AE)),
      light: (Color(0xFF90A4AE), Color(0xFFC3D2D9)),
      glyph: Icons.science,
      watermark: 'd'),
};

PluginCoverDesign? _designOf(String id) {
  final g = id.toLowerCase();
  for (final key in _designs.keys) {
    if (g.contains(key)) {
      return _designs[key];
    }
  }
  return null;
}

/// 用户是否为该磁贴自定义过底色（自定义 → 封面让位素面，尊重用户选择）。
bool pluginCoverCustomOverride(Map<String, dynamic> pageCfg, String tileId) {
  final item = pageCfg[tileId];
  return item != null && item['c'] != null;
}

/// 手作封面面：纯色底（按外观模式降饱和）+ 右下字符水印 + 居中主图形。
Widget pluginCoverFace(
    String id, double side, Color onColor, PluginCoverDesign design) {
  final glyphSize = (side * 0.26).clamp(28.0, 64.0);
  final base = tileFaceColor(design.forMode.$2);
  final on = tileFaceOnColor(base);
  return ClipRect(
    child: Container(
      color: base,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -6,
            bottom: -18,
            child: Text(
              design.watermark,
              style: TextStyle(
                  fontSize: side * 0.42,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  color: on.withValues(alpha: 0.16)),
            ),
          ),
          Center(
            child: Icon(design.glyph,
                size: glyphSize, color: on.withValues(alpha: 0.95)),
          ),
        ],
      ),
    ),
  );
}

/// 封面面入口：有设计稿 → 手作封面；无 → null（调用方回退能力图形）。
Widget? pluginCover(BuildContext ctx, String id, double side, Color onColor) {
  final design = _designOf(id);
  if (design == null) {
    return null;
  }
  return pluginCoverFace(id, side, onColor, design);
}

/// 磁贴默认底色锚（按外观模式取当前稿的主色；铭牌面 onColor 由框架计算）。
Color pluginCoverBaseColor(String id, Color fallback) =>
    _designOf(id)?.forMode.$2 ?? fallback;

/// 插件字符水印（未知插件返回 null，由调用方按名称首字回退）。
String? pluginCoverWatermark(String id) => _designOf(id)?.watermark;
