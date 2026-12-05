/// MaterialApp 主题装配（唯一入口；黑/白双态，accent 来自设置）。
library;

import 'package:flutter/material.dart';

import '../../ui-base/theme/design_tokens.dart';

/// 去掉 Android 的拉伸光晕与回弹：Zune 的滚动是干净的、立刻停住的。
class ZuneScrollBehavior extends MaterialScrollBehavior {
  const ZuneScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
          BuildContext context, Widget child, ScrollableDetails details) =>
      child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

/// 构建主题。[accent] 为用户选定的 WP 色板色值；[brightness] 定亮/暗态。
/// 全部令牌色按**参数态**取色（IaColors.paletteFor）——theme/darkTheme
/// 两对象恒为各自态的成对配色，MaterialApp 依 themeMode 二选一，不再
/// 依赖全局静态态的时序（IaColors.apply 仍由 app 根先行调用，供组件级
/// IaColors.* 取色与生效主题态保持一致）。
ThemeData buildIaTheme(
    {required Color accent, required IaBrightness brightness}) {
  final set = IaColors.paletteFor(brightness);
  final p = IaPalette(accent: accent, set: set, brightness: brightness);
  final isDark = brightness == IaBrightness.dark;
  final schemeBrightness =
      isDark ? Brightness.dark : Brightness.light;

  final colorScheme = ColorScheme(
    brightness: schemeBrightness,
    primary: p.accent,
    onPrimary: set.onAccent,
    secondary: p.accent,
    onSecondary: set.onAccent,
    surface: set.canvas,
    onSurface: set.textHi,
    surfaceContainerHighest: set.canvas,
    onSurfaceVariant: set.textMid,
    outline: set.hairlineStrong,
    error: set.error,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: schemeBrightness,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: set.canvas,
    canvasColor: set.canvas,
    extensions: [p],
    // Zune 没有 Material 水波纹：点按只让 accent 微微透出，保持画面安静。
    splashFactory: NoSplash.splashFactory,
    highlightColor: p.accent.withValues(alpha: 0.06),
    hoverColor: p.accent.withValues(alpha: 0.05),
    focusColor: p.accent.withValues(alpha: 0.08),
    iconTheme: IconThemeData(color: set.textMid, size: 22),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: set.textHi,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: set.canvas,
      modalBackgroundColor: set.canvas,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: set.canvas,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(0),
      thumbVisibility: const WidgetStatePropertyAll(false),
      radius: Radius.zero,
      thumbColor: WidgetStatePropertyAll(set.textLow),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: 0.28),
      selectionHandleColor: p.accent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      hintStyle: TextStyle(
          color: set.textLow,
          fontWeight: IaType.light),
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: set.hairlineStrong),
      ),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: p.accent),
      ),
      contentPadding: const EdgeInsets.symmetric(
          horizontal: IaSpacing.s, vertical: IaSpacing.m),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.accent,
      inactiveTrackColor: set.hairlineStrong,
      thumbColor: p.accent,
      trackHeight: 2,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    ),
    dividerTheme: DividerThemeData(
        color: set.hairline, thickness: IaSpacing.hairline, space: 1),
    listTileTheme: ListTileThemeData(
      iconColor: set.textMid,
      titleTextStyle: TextStyle(
          fontSize: IaType.list, color: set.textHi, fontWeight: IaType.regular),
      subtitleTextStyle: TextStyle(
          fontSize: 14, color: set.textMid, fontWeight: IaType.regular),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: p.accent),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: set.textHi,
        side: BorderSide(color: set.hairlineStrong),
        shape: const RoundedRectangleBorder(),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: p.accent,
        surfaceTintColor: Colors.transparent,
        side: BorderSide(color: p.accent),
        shape: const RoundedRectangleBorder(),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      side: BorderSide(color: set.hairlineStrong),
      labelStyle: TextStyle(fontSize: 14, color: set.textHi),
      shape: const RoundedRectangleBorder(),
    ),
    progressIndicatorTheme:
        ProgressIndicatorThemeData(color: p.accent),
  );
}
