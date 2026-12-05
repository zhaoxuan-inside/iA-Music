/// 外观双态冒烟：真实 IaApp 链路（appearance → IaColors.apply 静态态 →
/// themeMode → MaterialApp 实际生效主题）验证「白天=白底黑字、黑夜=黑底
/// 白字」；含 Hub 主壳的外观切换回归——壳与各屏读的 IaColors.* 是全局
/// 静态，模式切换必须整壳重建（换键），否则画布停在上次模式颜色、与
/// 重建过的页面文字混色（白底白字/黑底黑字，真机实测复现过）。
library;

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/app.dart';
import 'package:ia_music/app/providers.dart';
import 'package:ia_music/base/storage/database.dart' show IaDatabase;
import 'package:ia_music/ui-base/theme/design_tokens.dart';
import 'package:ia_music/abstract/models/playback.dart';
import 'package:ia_music/abstract/models/playlist.dart';
import 'package:ia_music/abstract/models/track.dart';
import 'package:ia_music/ui-service/collect/collect_state.dart';
import 'package:ia_music/ui-service/enrich/enrich_state.dart';
import 'package:ia_music/ui-service/library/library_state.dart';
import 'package:ia_music/ui-service/listen/listen_state.dart';
import 'package:ia_music/ui-service/shared/media_state.dart';
import 'package:ia_music/ui-service/play/playback_state.dart';
import 'package:ia_music/ui-service/playlists/playlist_state.dart';
import 'package:ia_music/ui-service/settings/settings_state.dart';
import 'package:ia_music/ui-service/shared/tile_config.dart';

class _MutableSettings extends SettingsController {
  _MutableSettings(this.init);

  SettingsState init;

  @override
  SettingsState build() => init;
}

class _FakeEnrich extends EnrichController {
  @override
  EnrichState build() => const EnrichState();

  @override
  Future<void> resumeIfNeeded() async {}
}

class _FakePlayback extends PlaybackController {
  _FakePlayback(this.initial);

  final PlaybackSnapshot initial;

  @override
  PlaybackSnapshot build() => initial;
}

SettingsState _state(String appearance, {bool onboardingDone = true}) =>
    SettingsState(
      appearance: appearance,
      onboardingDone: onboardingDone,
      loaded: true,
    );

Future<void> _pumpApp(
  WidgetTester tester, {
  _MutableSettings? settings,
}) async {
  final db = IaDatabase.connect(NativeDatabase.memory());
  addTearDown(db.close);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dbProvider.overrideWith((ref) => db),
      if (settings != null)
        settingsProvider.overrideWith(() => settings)
      else
        settingsProvider.overrideWith(() => _MutableSettings(_state(
              AppearanceMode.light,
            ))),
      enrichProvider.overrideWith(_FakeEnrich.new),
      playbackProvider.overrideWith(() => _FakePlayback(PlaybackSnapshot(
            queue: const <Track>[],
            index: -1,
            playing: false,
            loading: false,
            ended: false,
            positionMs: 0,
            volume: 100,
            shuffle: false,
            repeat: RepeatMode.off,
            sleepEndsAt: null,
          ))),
      coverProvider.overrideWith((ref, key) async => null),
      favoritesSetProvider.overrideWith((ref) => Stream.value(const <int>{})),
      tracksProvider.overrideWith((ref, sort) => Stream.value(const <Track>[])),
      trackCountProvider.overrideWith((ref) => Stream.value(0)),
      artistsProvider.overrideWith((ref) => Stream.value(const <ArtistGroup>[])),
      albumsProvider.overrideWith((ref) => Stream.value(const <AlbumGroup>[])),
      recentAddedAlbumsProvider
          .overrideWith((ref) => Stream.value(const <AlbumGroup>[])),
      topTracksProvider
          .overrideWith((ref) => Stream.value(const <TrackPlays>[])),
      historyProvider
          .overrideWith((ref) => Stream.value(const <HistoryItem>[])),
      playlistListProvider
          .overrideWith((ref) => Stream.value(const <Playlist>[])),
      collectTasksProvider
          .overrideWith((ref) => Stream.value(const <CollectTaskRow>[])),
      enrichStagesProvider
          .overrideWith((ref) => Stream.value(const <EnrichStage>[])),
      tileConfigProvider.overrideWith((ref) async => const {}),
    ],
    child: const IaApp(),
  ));
  await tester.pump();
  await tester.pump();
}

/// MaterialApp 实际生效的主题（Onboarding Scaffold 挂在主题下的 context）。
ThemeData _resolvedTheme(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(Scaffold).first));

/// Hub 主壳 Scaffold 的画布（最外层 Material 的 color）。
Color _shellCanvas(WidgetTester tester) =>
    tester.widget<Material>(find.byType(Material).first).color ??
    const Color(0x00000000);

void main() {
  testWidgets('外观=白天：白底黑字（先跑白天，逼静态态离开默认暗态）', (tester) async {
    await _pumpApp(tester, settings: _MutableSettings(_state(
          AppearanceMode.light,
          onboardingDone: false,
        )));
    expect(_resolvedTheme(tester).scaffoldBackgroundColor,
        const Color(0xFFFFFFFF), reason: '白天背景纯白');
    expect(_resolvedTheme(tester).extension<IaPalette>()?.brightness,
        IaBrightness.light);
    final skip = tester.widget<Text>(find.text('跳过'));
    expect((skip.style?.color)!.computeLuminance(), lessThan(0.5),
        reason: '白天文字黑');
  });

  testWidgets('外观=黑夜：黑底白字', (tester) async {
    await _pumpApp(tester,
        settings: _MutableSettings(_state(
          AppearanceMode.dark,
          onboardingDone: false,
        )));
    expect(_resolvedTheme(tester).scaffoldBackgroundColor,
        const Color(0xFF000000), reason: '黑夜背景纯黑');
    expect(IaColors.mode, IaBrightness.dark);
    final skip = tester.widget<Text>(find.text('跳过'));
    expect((skip.style?.color)!.computeLuminance(), greaterThan(0.5),
        reason: '黑夜文字白');
  });

  testWidgets('外观切换：整壳重建取色（const 壳不得冻结画布）', (tester) async {
    final settings = _MutableSettings(_state(AppearanceMode.light));
    await _pumpApp(tester, settings: settings);
    // 羽化入场落定（避免半程透明干扰取色断言）
    await tester.pump(
        IaMotion.feather + IaMotion.featherStep * IaMotion.featherMaxItems);
    expect(_shellCanvas(tester), const Color(0xFFFFFFFF), reason: '白天画布白');

    // 用户选黑夜 → 生效态变 ⇒ 整壳换键重建，画布与文字必须一起跟随
    settings
      ..init = _state(AppearanceMode.dark)
      ..state = _state(AppearanceMode.dark);
    await tester.pump();
    await tester.pump(
        IaMotion.feather + IaMotion.featherStep * IaMotion.featherMaxItems);
    expect(_shellCanvas(tester), const Color(0xFF000000),
        reason: '黑夜画布黑（修复前：壳冻结在上次模式的画布色）');
    expect(IaColors.mode, IaBrightness.dark);
  });

  // 「跟随系统 + 运行中系统亮度切换」在 widget 测试环境不可端到端模拟：
  // platformBrightnessTestValue 只覆盖 dispatcher 层，MaterialApp 解析链
  // 的 View 层亮度在测试环境与宿主机耦合，两层取值不一致导致假失败。
  // 真机上系统切换走标准 WidgetsBindingObserver 链路（框架保证），且
  // theme/darkTheme 已按参数态绑定成对配色（见 theme_tokens_test），
  // 模式重解析即时正确、不再依赖静态态时序。
}
