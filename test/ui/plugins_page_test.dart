/// 插件页磁贴墙与配置页冒烟：双面磁贴（封面面图形 / 铭牌面名称版本）/
/// 返回钮隐藏 / 随机反转落到铭牌面 / 磁贴点入配置。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/abstract/plugin_core/plugin_manifest.dart';
import 'package:ia_music/app/theme/app_theme.dart';
import 'package:ia_music/ui-base/theme/design_tokens.dart';
import 'package:ia_music/ui-base/ui_kit.dart';
import 'package:ia_music/ui-service/plugins/plugin_state.dart';
import 'package:ia_music/ui-service/plugins/plugins_page.dart';
import 'package:ia_music/ui-service/shared/tile_config.dart';

InstalledPlugin _plugin({
  required String id,
  required String name,
  required String version,
  List<String> caps = const [],
  bool enabled = true,
}) =>
    InstalledPlugin(
      manifest: PluginManifest(
          id: id, name: name, version: version, api: 1, capabilities: caps),
      enabled: enabled,
      installedAt: DateTime(2024, 1, 1),
      filePath: '/p/$id/main.js',
      sha256: '',
    );

/// 假控制器：直接回放给定状态（不触真实注册表）。
class _FakePlugins extends PluginsController {
  _FakePlugins(this.initial);

  final PluginsState initial;

  @override
  PluginsState build() => initial;
}

Widget _app(PluginsState st) => ProviderScope(
      overrides: [
        pluginsProvider.overrideWith(() => _FakePlugins(st)),
        marketUrlProvider.overrideWith((ref) async => ''),
        tileConfigProvider.overrideWith((ref) async => const {}),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildIaTheme(accent: kDefaultAccent, brightness: IaBrightness.dark),
        home: const Scaffold(body: PluginsPage()),
      ),
    );

void main() {
  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  // 翻出窗口逐片随机（起点 1.2~6.56s）：步进扫描命中背面可见窗
  // （~2.8s ≫ 100ms 步长，不会跳过；12s 预算 ≥ 10s 周期，必命中）
  Future<bool> stepUntil(WidgetTester tester, bool Function() hit) async {
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (hit()) {
        return true;
      }
    }
    return false;
  }

  testWidgets('插件页 · 磁贴墙：无返回钮，封面面图形，反转后铭牌面名称/版本', (tester) async {
    await phone(tester);
    await tester.pumpWidget(_app(PluginsState(installed: [
      _plugin(
          id: 'src.a',
          name: '演示源',
          version: '1.2.0',
          caps: ['source']),
      _plugin(id: 'tool.b', name: '小工具', version: '0.3.1', enabled: false),
    ])));
    await tester.pump();

    // 后退按钮已删除（WP 式：靠系统返回）
    expect(find.byIcon(Icons.arrow_back_ios_new), findsNothing);
    // 初始封面面：source 用音符图标，其余扩展用拼图图标；添加磁贴在位
    expect(find.byIcon(Icons.music_note_outlined), findsOneWidget);
    expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(find.text('添加插件'), findsOneWidget);

    // 磁贴换面（每片独立随机计数器）→ 数据视图面：名称小字置顶 + 大字版本
    // + 能力/状态行。封面面本身带名称文本，故以版本号作为数据面标记；
    // 两片计数器独立，各自扫窗断言。
    expect(
        await stepUntil(
            tester, () => find.text('v1.2.0').evaluate().isNotEmpty),
        isTrue,
        reason: '演示源磁贴必经随机换面窗口露出数据面');
    expect(find.text('v1.2.0'), findsOneWidget);
    expect(
        await stepUntil(
            tester, () => find.text('v0.3.1').evaluate().isNotEmpty),
        isTrue,
        reason: '小工具磁贴必经随机换面窗口露出数据面');
    expect(find.textContaining('已禁用'), findsOneWidget);
  });

  testWidgets('插件页 · 点磁贴进配置页（启停开关 + 卸载行）', (tester) async {
    await phone(tester);
    await tester.pumpWidget(_app(PluginsState(installed: [
      _plugin(
          id: 'src.a',
          name: '演示源',
          version: '1.2.0',
          caps: ['source']),
    ])));
    await tester.pump();
    // 翻出起点随机 → 扫描到铭牌面再按名称点入
    expect(
        await stepUntil(
            tester, () => find.text('演示源').evaluate().isNotEmpty),
        isTrue,
        reason: '一周期内必经随机翻面窗口');

    await tester.tap(find.text('演示源'));
    await tester.pumpAndSettle();

    // 配置页：标题（名称）与副题（版本）分开
    expect(find.text('v1.2.0'), findsOneWidget);
    expect(find.byType(WpSwitch), findsOneWidget);
    expect(find.text('已启用'), findsOneWidget);
    expect(find.text('卸载插件'), findsOneWidget);
  });
}
