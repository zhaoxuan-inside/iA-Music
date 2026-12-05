/// 设计令牌双态翻转：亮态白基板黑字阶、暗态黑基板白字阶；
/// 面板/抬升/遮罩随态换向；图上文字恒白。
/// （白天模式曾只翻文字不翻背景——本测试钉死「成对翻转」契约。）
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/theme/app_theme.dart';
import 'package:ia_music/ui-base/theme/design_tokens.dart';

void main() {
  setUp(() => IaColors.apply(IaBrightness.dark));
  tearDown(() => IaColors.apply(IaBrightness.dark));

  test('亮态：白基板 + 黑字阶 + 白面板 + 黑抬升', () {
    IaColors.apply(IaBrightness.light);
    expect(IaColors.canvas, const Color(0xFFFFFFFF));
    expect(IaColors.textHi, const Color(0xE6000000));
    expect(IaColors.textMid, const Color(0x8C000000));
    expect(IaColors.panel, const Color(0xFAFFFFFF));
    expect(IaColors.raise, const Color(0x0A000000));
    expect(IaColors.barrier, const Color(0x73000000));
  });

  test('暗态：黑基板 + 白字阶 + 黑面板 + 白抬升', () {
    IaColors.apply(IaBrightness.dark);
    expect(IaColors.canvas, const Color(0xFF000000));
    expect(IaColors.textHi, const Color(0xEBFFFFFF));
    expect(IaColors.textMid, const Color(0x8CFFFFFF));
    expect(IaColors.panel, const Color(0xF5000000));
    expect(IaColors.raise, const Color(0x0DFFFFFF));
    expect(IaColors.barrier, const Color(0x8C000000));
  });

  test('图上文字恒白：亮暗同值（作品图上的字不随态翻转）', () {
    expect(IaColors.onArtwork, const Color(0xEBFFFFFF));
    expect(IaColors.onArtworkLow, const Color(0x8CFFFFFF));
    IaColors.apply(IaBrightness.light);
    expect(IaColors.onArtwork, const Color(0xEBFFFFFF),
        reason: '亮态下图上文字仍恒白');
  });

  test('主题装配绑定参数态：静态态错位也不污染 theme/darkTheme 对象', () {
    // 静态态故意停在亮态——buildIaTheme(dark) 仍必须是暗态成对配色。
    // （旧实现读全局静态态，theme/darkTheme 两对象恒为同色，模式生效
    // 全押静态态时序——本测试钉死「参数态绑定」契约。）
    IaColors.apply(IaBrightness.light);
    final dark =
        buildIaTheme(accent: kDefaultAccent, brightness: IaBrightness.dark);
    expect(dark.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(dark.colorScheme.onSurface, const Color(0xEBFFFFFF));
    expect(dark.brightness, Brightness.dark);
    final light =
        buildIaTheme(accent: kDefaultAccent, brightness: IaBrightness.light);
    expect(light.scaffoldBackgroundColor, const Color(0xFFFFFFFF));
    expect(light.colorScheme.onSurface, const Color(0xE6000000));
    expect(light.brightness, Brightness.light);
  });
}
