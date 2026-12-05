/// 歌曲处理页冒烟：磁贴墙排版语言（自由格点默认排布）+
/// 三态数字 + 提取磁贴点入详情页 + 失败列表复制日志。
///
/// 遵守 UI 冒烟纪律（同 layout_smoke_test）：不碰真实数据库——drift 流查询
/// 在 widget 测试收尾 dispose 时要排定时器（StreamQueryStore.markAllClosed），
/// 会触发「Timer still pending」断言；数据 provider 用 Stream.value 最小
/// override。补全失败记录（KV 持久化）同样 override 掉。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/theme/app_theme.dart';
import 'package:ia_music/ui-base/theme/design_tokens.dart';
import 'package:ia_music/base/storage/database.dart';
import 'package:ia_music/abstract/models/track.dart';
import 'package:ia_music/ui-service/collect/collect_state.dart';
import 'package:ia_music/ui-service/enrich/enrich_state.dart';
import 'package:ia_music/ui-service/enrich/process_failures.dart';
import 'package:ia_music/ui-service/shared/tile_config.dart';
import 'package:ia_music/ui-service/enrich/process_page.dart';

CollectTaskRow _row(int id, String title, CollectStatusCol status,
        int progress,
        {String? errorText}) =>
    CollectTaskRow(
      id: id,
      source: 'direct',
      query: '',
      url: 'http://x/$id.mp3',
      title: title,
      artist: '',
      status: status,
      progress: progress,
      errorText: errorText,
      createdAt: DateTime(2024, 1, 1),
    );

/// 阶段口径与 DAO 一致：歌名/歌词/封面/歌手 + 歌词表征/歌曲表征（原
/// 「向量」拆分），三态：成功/失败/等待。
const _stages = [
  EnrichStage('歌名', 2, 1, 10),
  EnrichStage('歌词', 1, 2, 10),
  EnrichStage('封面', 5, 0, 10),
  EnrichStage('歌手', 1, 0, 10),
  EnrichStage('歌词表征', 0, 0, 10),
  EnrichStage('歌曲表征', 0, 0, 10),
];

/// 补全失败列表替身（真实实现经 settings KV 落库，测试不碰 DB）。
class _FakeEnrichFailures extends ProcessFailureController {
  _FakeEnrichFailures(this.initial);

  final List<ProcessFailure> initial;

  @override
  List<ProcessFailure> build() => initial;
}

void main() {
  Future<void> pumpPage(
    WidgetTester tester, {
    List<CollectTaskRow>? rows,
    List<ProcessFailure> enrichFailures = const [],
    Widget home = const ProcessPage(),
  }) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        collectTasksProvider.overrideWith((ref) => Stream.value(rows ?? [
              _row(1, '完成歌', CollectStatusCol.done, 100),
              _row(2, '失败歌', CollectStatusCol.failed, 40,
                  errorText: '音频流下载失败：HTTP 404'),
              _row(3, '等待歌', CollectStatusCol.pending, 0),
            ])),
        enrichStagesProvider.overrideWith((ref) => Stream.value(_stages)),
        enrichFailuresProvider
            .overrideWith(() => _FakeEnrichFailures(enrichFailures)),
        tileConfigProvider.overrideWith((ref) async => const {}),
      ],
      child: MaterialApp(
        theme: buildIaTheme(accent: Color(0xFF207227), brightness: IaBrightness.dark),
        home: home,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// 磁贴定位统一走 tile key（封面面/数据面/换面中间帧都会挂载同文本，
  /// find.text 会撞双挂载）。
  Finder tile(String label) => find.byKey(ValueKey('process-tile-$label'),
      skipOffstage: false);

  testWidgets('磁贴墙排版语言：自由格点（6 列）默认排布', (tester) async {
    await pumpPage(tester);

    // 全部磁贴在位（提取 + 六阶段替身）
    for (final label in ['提取', '歌名', '歌词', '封面', '歌手', '歌词表征', '歌曲表征']) {
      expect(tile(label), findsOneWidget, reason: '$label 磁贴在位');
    }

    // 2 列不变式排布（unit=(800-8)/2=396）：提取 2×1 @r0 整行；
    // 歌名/歌词 @r1 两小一行；封面/歌手 @r2；歌词表征 @r3c0（r3c1 为
    // 2×2 放不下的空位）；歌曲表征 2×2 @r4 换行。
    double topOf(String label) => tester.getTopLeft(tile(label)).dy;
    double leftOf(String label) => tester.getTopLeft(tile(label)).dx;
    final topExtract = topOf('提取');
    final row1 = topOf('歌名');
    expect(row1, greaterThan(topExtract), reason: '提取长方形独占一行');
    expect(topOf('歌词'), row1, reason: '两小磁贴并排占满一行（2小=1长面积）');
    expect(leftOf('歌词'), greaterThan(leftOf('歌名')), reason: '两小左右并排');
    await tester.pump(const Duration(milliseconds: 1200)); // FeatherIn 全落定
    final row3 = topOf('歌词表征');
    expect(row3, greaterThan(row1), reason: '排满换行');
    expect(topOf('歌曲表征'), greaterThan(row3),
        reason: '2×2 在 r3c1 放不下 → 换行到 r4（行优先占格不跳格）');

    // 宽度口径：提取 2×1 = 歌词 1×1 的两倍 + 间距
    final wWide = tester.getSize(tile('提取')).width;
    final wSmall = tester.getSize(tile('歌词')).width;
    expect(wWide, closeTo(wSmall * 2 + 8, 0.5), reason: '长方形占两列');

    // 三态数字（数据面按周期换出——步进扫描命中歌词磁贴的数据面窗口）：
    // 歌词 1 成功 / 2 失败 / 7 等待，搜索不到已并入失败，无灰档
    final lyricsTile = tile('歌词');
    var sawLyricsBack = false;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find
          .descendant(
              of: lyricsTile, matching: find.text('歌词 · 进度'))
          .evaluate()
          .isNotEmpty) {
        sawLyricsBack = true;
        break;
      }
    }
    expect(sawLyricsBack, isTrue, reason: '歌词磁贴一周期内必经随机换面窗口');
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('1 成功')),
        findsOneWidget);
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('2 失败')),
        findsOneWidget);
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('7 等待')),
        findsOneWidget);
  });

  testWidgets('手机宽度 390：2 列不变式墙无溢出（真机回归）', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    // 无渲染异常（2 列原生布局：unit ≈ 174px，面积不变式口径）
    expect(tester.takeException(), isNull);
    // 磁贴仍在（歌曲表征磁贴为 2×2 默认）
    expect(tile('提取'), findsOneWidget);
    expect(tile('歌曲表征'), findsOneWidget);
  });

  testWidgets('提取磁贴点入任务详情页', (tester) async {
    await pumpPage(tester);

    // 封面面即身份面：点任务名磁贴本身进入详情
    await tester.tap(tile('提取'));
    // 配置页无磁贴翻转，pumpAndSettle 安全（与列表测试的定时 pump 区分）
    await tester.pumpAndSettle();

    expect(find.text('提取详情'), findsOneWidget);
    expect(find.text('完成歌'), findsOneWidget);
  });

  testWidgets('无底部运行中文案与失败列表', (tester) async {
    await pumpPage(tester, enrichFailures: [
      ProcessFailure(
        at: DateTime(2023, 12, 31, 12),
        kind: '歌名·歌词',
        title: '抖动歌',
        detail: 'Failed host lookup: fake.test',
      ),
    ]);

    expect(find.text('运行中…'), findsNothing);
    expect(find.text('重试全部失败项'), findsNothing);
    expect(find.textContaining('提取 · 失败歌'), findsNothing);
    expect(find.textContaining('歌名·歌词 · 抖动歌'), findsNothing);
  });
}