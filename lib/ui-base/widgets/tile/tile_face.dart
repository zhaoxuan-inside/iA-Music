/// 磁贴封面与规格定义（ui-base/widgets/tile）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/design_tokens.dart';

typedef TileFaceBuilder = Widget Function(
    BuildContext context, double side, Color onColor);

/// 封面底色的外观模式适配（1.0.5 规范：保持纯饱和色）。
Color tileFaceColor(Color base) => base;

/// 封面底色上的高对比前景色（极亮底用深黑，其余用纯白）。
Color tileFaceOnColor(Color faceBg) =>
    faceBg.computeLuminance() > 0.72 ? const Color(0xE6000000) : Colors.white;

/// 统一封面页（1.0.5 歌曲处理页风格：纯饱和色 + 简洁语义字符 Logo）：
/// 纯饱和色底 + 右下角 0.28 出血大水印 + 左上 kicker 与 44px 主字符 Logo
/// + 左下 21px 细体标题。
class TileCoverFace extends StatelessWidget {
  const TileCoverFace({
    required this.title,
    this.color,
    this.logo,
    this.glyph,
    this.kicker,
    this.watermark,
    this.onColor,
    super.key,
  });

  final String title;
  final Color? color;

  /// 简洁语义字符 logo（如 `≡`、`∴`、`♥`、`▶`）；缺省回退 `♪`。
  final String? logo;
  final IconData? glyph;
  final String? kicker;
  final String? watermark;
  final Color? onColor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      final minSide = math.min(w, h);
      final bg = tileFaceColor(color ?? const Color(0xFF2B2B2B));
      final on = onColor ?? tileFaceOnColor(bg);
      final sym = logo ?? '♪';
      final mark = watermark ?? sym;
      final showKicker = kicker != null && minSide >= 110;
      final logoSize = minSide < 110 ? 28.0 : 44.0;
      final titleSize = minSide < 110 ? 13.0 : 21.0;

      return ClipRect(
        child: Container(
          color: bg,
          child: Stack(
            children: [
              // 右下角出血大字符水印（0.28 透明度，1.0.5 规范）
              Positioned(
                right: -minSide * 0.08,
                bottom: -minSide * 0.08,
                child: Text(
                  mark,
                  style: TextStyle(
                    fontSize: minSide * 0.62,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: on.withValues(alpha: 0.28),
                  ),
                ),
              ),
              // 左上角 kicker（可选）
              if (showKicker)
                Positioned(
                  left: 12,
                  top: 10,
                  child: Text(
                    kicker!,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 2,
                      color: on.withValues(alpha: 0.72),
                    ),
                  ),
                ),
              // 左上主字符 logo（44px 细体，图形兜底）
              Positioned(
                left: 14,
                top: showKicker ? h * 0.20 : 14,
                child: glyph != null
                    ? Icon(glyph, size: logoSize, color: on)
                    : Text(
                        sym,
                        style: TextStyle(
                          fontSize: logoSize,
                          height: 1,
                          fontWeight: FontWeight.w300,
                          color: on,
                        ),
                      ),
              ),
              // 左下名称（21px 细体，身份锚定）
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Text(
                  title,
                  maxLines: h < 110 ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: titleSize,
                    height: 1.15,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 1,
                    color: on,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

/// 磁贴规格（页面注册面）。
class TileSpec {
  const TileSpec({
    required this.tileId,
    this.defaultW = 1,
    this.defaultH = 1,
    required this.defaultColor,
    required this.covers,
    this.name,
    this.infoWide,
    this.infoTall,
    this.infoLarge,
    this.onTap,
    this.onLongPress,
    this.onDelete,
  });

  final String tileId;

  /// 默认形状（自由格点；1×1 小 / 2×1 长 / 2×2 大）。
  final int defaultW;
  final int defaultH;

  /// 默认底色（被用户自定义色覆盖）。
  final Color defaultColor;

  /// 封面面（≥1；≥2 时按周期轮转，换面动效按形状带分型）。
  final List<TileFaceBuilder> covers;

  /// 数据面（按形状带取内容）：小=1×1 / 宽=2×1 / 竖=1×2 / 大=2×2；
  /// 缺档回退（大→宽/竖→小，竖→宽→小）。null = 无数据面（不参与换出）。
  final TileFaceBuilder? name;
  final TileFaceBuilder? infoWide;
  final TileFaceBuilder? infoTall;
  final TileFaceBuilder? infoLarge;

  /// 点击 = 详情页（歌曲磁贴即播放页）。
  final VoidCallback? onTap;

  /// 页面级短长按菜单（~500ms 触发）。与 3s 编辑长按共存：满 3s 时若菜单
  /// 已被本磁贴打开，框架收掉它再进编辑——两种长按语义不互相吞。
  final VoidCallback? onLongPress;

  /// 编辑态右上 ×：内容级删除（卸载插件 / 删除歌单 / 清理处理数据…）。
  /// null = 不显 ×。破坏性动作由实现方自行确认。
  final Future<void> Function()? onDelete;
}

