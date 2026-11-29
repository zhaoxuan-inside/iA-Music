/// 插件封面设计——每插件一版手作封面（气质底色渐变 + 主图形 + 水印字）。
///
/// 插件是外来件，封面按其品牌/内容气质定妆，**独立于主题色**：B 站粉、
/// YouTube 红、Audius 紫、LibriVox 青绿……一眼认源。未知 id 无设计稿，
/// 回退为框架底色 + 能力图形（调用方处理）。
/// 用户在磁贴编辑里自定义过底色 → 命中 [pluginCoverCustomOverride]，
/// 封面让位为素面（尊重用户选择）。
library;

import 'package:flutter/material.dart';

/// 单插件封面设计稿。
class PluginCoverDesign {
  const PluginCoverDesign({
    required this.base,
    required this.deep,
    required this.glyph,
    required this.watermark,
  });

  /// 主色（渐变低端 + 磁贴默认底色锚）。
  final Color base;

  /// 渐变深端（顶暗底亮或顶亮底暗按观感定）。
  final Color deep;

  /// 主图形。
  final IconData glyph;

  /// 水印字母（右下角，低透明度大字）。
  final String watermark;
}

const Map<String, PluginCoverDesign> _designs = {
  'bilibili': PluginCoverDesign(
      base: Color(0xFFFB7299),
      deep: Color(0xFFD94E7E),
      glyph: Icons.smart_display,
      watermark: 'b'),
  'youtube': PluginCoverDesign(
      base: Color(0xFFE62117),
      deep: Color(0xFFB3140D),
      glyph: Icons.smart_display,
      watermark: 'y'),
  'jamendo': PluginCoverDesign(
      base: Color(0xFFFF7043),
      deep: Color(0xFFE64A19),
      glyph: Icons.music_note,
      watermark: 'j'),
  'audius': PluginCoverDesign(
      base: Color(0xFF9C4DFF),
      deep: Color(0xFF7C3AED),
      glyph: Icons.headphones,
      watermark: 'a'),
  'internetarchive': PluginCoverDesign(
      base: Color(0xFF546E7A),
      deep: Color(0xFF37474F),
      glyph: Icons.account_balance,
      watermark: 'i'),
  'librivox': PluginCoverDesign(
      base: Color(0xFF00897B),
      deep: Color(0xFF00695C),
      glyph: Icons.auto_stories,
      watermark: 'l'),
  'podcast': PluginCoverDesign(
      base: Color(0xFF7E57C2),
      deep: Color(0xFF5E35B1),
      glyph: Icons.podcasts,
      watermark: 'p'),
  'subsonic': PluginCoverDesign(
      base: Color(0xFF2FA360),
      deep: Color(0xFF1E7A46),
      glyph: Icons.library_music,
      watermark: 's'),
  'demo': PluginCoverDesign(
      base: Color(0xFF90A4AE),
      deep: Color(0xFF607D8B),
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

/// 手作封面面：气质渐变底 + 右下水印字 + 居中主图形。
Widget pluginCoverFace(
    String id, double side, Color onColor, PluginCoverDesign design) {
  final glyphSize = (side * 0.26).clamp(28.0, 64.0);
  return Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [design.deep, design.base],
      ),
    ),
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
                color: Colors.white.withValues(alpha: 0.14)),
          ),
        ),
        Center(
          child: Icon(design.glyph,
              size: glyphSize, color: Colors.white.withValues(alpha: 0.95)),
        ),
      ],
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

/// 磁贴默认底色锚（铭牌面 onColor 由框架按此计算）。
Color pluginCoverBaseColor(String id, Color fallback) =>
    _designOf(id)?.base ?? fallback;
