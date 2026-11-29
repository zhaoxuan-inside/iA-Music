/// 开屏胶片页：文案随机渲染 + 点按换帧 + 末帧点按揭幕主界面。
/// 帧装配 provider 直接 override（不触曲库）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/theme/app_theme.dart';
import 'package:ia_music/app/theme/design_tokens.dart';
import 'package:ia_music/state/splash_providers.dart';
import 'package:ia_music/ui/splash/film_splash.dart';

void main() {
  final frames = [
    const SplashFrame(tagline: '让音乐自己说话', code: '01A'),
    const SplashFrame(tagline: '黑胶在转，时间在走', code: '02A'),
  ];

  Future<void> pumpGate(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        splashFramesProvider.overrideWith((ref) async => frames),
      ],
      child: MaterialApp(
        theme: buildIaTheme(
            accent: kDefaultAccent, brightness: IaBrightness.dark),
        home: const FilmSplashGate(child: Text('MAIN')),
      ),
    ));
    await tester.pump();
  }

  testWidgets('胶片开屏：型号字/时钟/文案/帧点渲染，上滑换帧（随片走带）', (tester) async {
    await pumpGate(tester);
    expect(find.text('让音乐自己说话'), findsOneWidget);
    expect(find.text('iA-MUSIC COLOR 400  ·  ▸ 01A'), findsOneWidget);
    expect(find.text('跳过 ›'), findsOneWidget);
    // 上滑 → 胶片走带换帧（帧号与文案推进）
    await tester.drag(find.byType(FilmSplashView), const Offset(0, -320));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('黑胶在转，时间在走'), findsOneWidget);
    expect(find.text('iA-MUSIC COLOR 400  ·  ▸ 02A'), findsOneWidget);
  });

  testWidgets('连续上滑 → 换帧 → 末帧揭幕主界面', (tester) async {
    await pumpGate(tester);
    expect(find.text('让音乐自己说话'), findsOneWidget);
    // 上滑一屏 → 换帧
    await tester.drag(find.byType(FilmSplashView), const Offset(0, -320));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('黑胶在转，时间在走'), findsOneWidget);
    // 末帧再上滑（过滑）→ 揭幕主界面
    await tester.drag(find.byType(FilmSplashView), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('MAIN'), findsOneWidget, reason: '揭幕后主界面可见');
    // 揭幕动画收尾（AnimatedSwitcher 420ms）
    await tester.pump(const Duration(milliseconds: 500));
  });
}
