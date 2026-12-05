/// 关于 > 日志 与二级日志页测试：
/// * 关于 > 日志：无「复制」「清除」钮，有持久化开关，点击进入二级页面；
/// * 二级日志页：按时间戳倒序、含时间戳、单条删除、批量删除、一键复制与一键导出。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/providers.dart';
import 'package:ia_music/app/theme/app_theme.dart';
import 'package:ia_music/ui-base/theme/design_tokens.dart';
import 'package:ia_music/abstract/settings/settings_service.dart';
import 'package:ia_music/ui-service/shared/diagnostics_state.dart';
import 'package:ia_music/ui-service/settings/settings_state.dart';
import 'package:ia_music/ui-base/widgets/wp_switch.dart';
import 'package:ia_music/ui-service/settings/about_page.dart';
import 'package:package_info_plus/package_info_plus.dart';

class _MemSettings implements SettingsService {
  final Map<String, String> _kv = {};
  @override
  Future<String?> getString(String key) async => _kv[key];
  @override
  Future<void> setString(String key, String value) async => _kv[key] = value;
  @override
  Future<int?> getInt(String key) async => int.tryParse(_kv[key] ?? '');
  @override
  Future<void> setInt(String key, int value) async => _kv[key] = '$value';
  @override
  Future<bool> getBool(String key, {bool fallback = false}) async {
    final v = _kv[key];
    return v == null ? fallback : v == '1' || v == 'true';
  }

  @override
  Future<void> setBool(String key, bool value) async =>
      _kv[key] = value ? '1' : '0';
  @override
  Future<double> getDouble(String key, {double fallback = 0}) async =>
      double.tryParse(_kv[key] ?? '') ?? fallback;
  @override
  Future<void> setDouble(String key, double value) async => _kv[key] = '$value';
  @override
  Future<Map<String, dynamic>?> getJsonObject(String key) async => null;
  @override
  Future<void> setJsonObject(String key, Map<String, dynamic> value) async {}
  @override
  Future<void> remove(String key) async => _kv.remove(key);
}

class _FakeTraceLog extends TraceLogController {
  _FakeTraceLog(this.initial);
  final List<DiagEntry> initial;

  @override
  TraceLogState build() => TraceLogState(entries: initial);
}

void main() {
  testWidgets('关于 > 日志：无复制/清除按钮，有开关，点击进二级页按时间倒序展示与单条/批量删除/复制',
      (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add(
            (call.arguments as Map<Object?, Object?>)['text'] as String);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    final tmpDir = Directory.systemTemp.createTempSync('log_page_test');
    addTearDown(() => tmpDir.deleteSync(recursive: true));

    final entries = [
      DiagEntry(
        at: DateTime(2026, 12, 5, 1, 0, 0),
        source: '旧来源',
        detail: '旧错误详情',
      ),
      DiagEntry(
        at: DateTime(2026, 12, 5, 2, 0, 0),
        source: '新来源',
        detail: '新错误详情',
      ),
      DiagEntry(
        at: DateTime(2026, 12, 5, 3, 0, 0),
        source: '最新来源',
        detail: '最新错误详情',
      ),
    ];

    IaColors.apply(IaBrightness.dark);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsServiceProvider.overrideWithValue(_MemSettings()),
          packageInfoProvider.overrideWith((_) async => PackageInfo(
                appName: 'iA-Music',
                packageName: 'com.hardstone.iamusic',
                version: '1.0.7',
                buildNumber: '42',
              )),
          cacheDirsProvider.overrideWith((_) async => CacheDirs(
                covers: tmpDir.path,
                lyrics: tmpDir.path,
                models: tmpDir.path,
                logs: tmpDir.path,
                plugins: tmpDir.path,
              )),
          traceLogProvider.overrideWith(() => _FakeTraceLog(entries)),
          diagnosticsProvider.overrideWith(DiagnosticsController.new),
          logPersistProvider.overrideWith(LogPersistController.new),
          autoPlayStartupProvider.overrideWith(AutoPlayStartupController.new),
          settingsProvider.overrideWith(SettingsController.new),
        ],
        child: MaterialApp(
          theme: buildIaTheme(
              accent: const Color(0xFFF1006E), brightness: IaBrightness.dark),
          home: const AboutSubPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 关于 > 日志：去掉「复制」「清除」按钮，保留开关
    expect(find.text('日志'), findsOneWidget);
    expect(find.text('复制'), findsNothing);
    expect(find.text('清除'), findsNothing);
    // WpSwitch 存在（自动播放 + 日志持久化）
    expect(find.byType(WpSwitch), findsNWidgets(2));

    // 点击进入二级日志页
    await tester.tap(find.text('日志'));
    await tester.pumpAndSettle();

    expect(find.text('系统日志'), findsOneWidget);
    expect(find.text('一键复制'), findsOneWidget);
    expect(find.text('一键导出'), findsOneWidget);
    expect(find.text('批量删除'), findsOneWidget);

    // 时间戳展示 & 倒序（最新在最前）
    expect(find.text('2026-12-05 03:00:00'), findsOneWidget);
    expect(find.text('2026-12-05 01:00:00'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('最新来源')).dy,
      lessThan(tester.getTopLeft(find.text('旧来源')).dy),
      reason: '按时间戳倒序展示',
    );

    // 一键复制（按时间倒序）
    await tester.tap(find.text('一键复制'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(copied.single, contains('2026-12-05 03:00:00 · 最新来源'));
    expect(copied.single.indexOf('最新来源'),
        lessThan(copied.single.indexOf('旧来源')));

    // 单条删除第一条（最新来源）
    await tester.tap(find.byIcon(Icons.delete_outline).first);
    await tester.pumpAndSettle();
    expect(find.text('最新来源'), findsNothing);

    // 批量删除剩余两条
    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除 (2)'));
    await tester.pumpAndSettle();
    expect(find.text('暂无日志'), findsOneWidget);

    // 排空 toast 挂起定时器与退场动画
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });
}
