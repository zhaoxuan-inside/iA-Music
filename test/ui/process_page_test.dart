/// 歌曲处理页冒烟：磁贴墙排版语言（2 列：两小磁贴一行/长方形独占一行）+
/// 三态数字 + 提取磁贴点入详情页 + 失败列表复制日志。
///
/// 遵守 UI 冒烟纪律（同 layout_smoke_test）：不碰真实数据库——drift 流查询
/// 在 widget 测试收尾 dispose 时要排定时器（StreamQueryStore.markAllClosed），
/// 会触发「Timer still pending」断言；数据 provider 用 Stream.value 最小
/// override。补全失败记录（KV 持久化）同样 override 掉。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/app/theme/app_theme.dart';
import 'package:ia_music/app/theme/design_tokens.dart';
import 'package:ia_music/data/database.dart';
import 'package:ia_music/domain/entities/track.dart';
import 'package:ia_music/state/collect_providers.dart';
import 'package:ia_music/state/enrich_controller.dart';
import 'package:ia_music/state/process_failures.dart';
import 'package:ia_music/state/tile_config.dart';
import 'package:ia_music/ui/enrich/process_page.dart';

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

/// 四阶段口径与 DAO 一致（歌名/歌词/封面/歌手）+ 向量（页面默认 wide，
/// 供排版语言断言），三态：成功/失败/等待。
const _stages = [
  EnrichStage('歌名', 2, 1, 10),
  EnrichStage('歌词', 1, 2, 10),
  EnrichStage('封面', 5, 0, 10),
  EnrichStage('歌手', 1, 0, 10),
  EnrichStage('向量', 0, 0, 10),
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

  testWidgets('磁贴墙排版语言：两小磁贴一行、长方形独占一行', (tester) async {
    await pumpPage(tester);

    // 全部标签在位（提取 + 五阶段替身）
    for (final label in ['提取', '歌名', '歌词', '封面', '歌手', '向量']) {
      expect(find.text(label), findsOneWidget, reason: '$label 磁贴在位');
    }

    // 2 列网格排版语言（2026-11-30 分档修订）：提取 wide → r0 整行；
    // 歌名 wide → r1 整行；歌词/封面 → r2；歌手 → r3；向量 large →
    // r4 起 2×2（TileWall 非虚拟化，视口外也断言得到）
    double topOf(String label) => tester.getTopLeft(find.text(label)).dy;
    final topExtract = topOf('提取');
    final row1 = topOf('歌名');
    final row2 = topOf('封面');
    expect(topOf('歌词'), row2, reason: '歌词/封面 两个小正方形一行');
    expect(row1, greaterThan(topExtract), reason: '提取长方形独占一行');
    expect(row2, greaterThan(row1), reason: '歌名长方形独占一行');
    final row3 = topOf('歌手');
    expect(row3, greaterThan(row2), reason: '歌手小正方形单独一行');
    expect(topOf('向量'), greaterThan(row3), reason: '向量大正方形独占两行');

    // 宽度口径：wide = 2×small + spacing
    final wWide =
        tester.getSize(find.byKey(const ValueKey('process-tile-提取'))).width;
    final wSmall =
        tester.getSize(find.byKey(const ValueKey('process-tile-歌词'))).width;
    expect(wWide, closeTo(wSmall * 2 + 8, 0.5), reason: '长方形占满整行');

    // 三态数字（进度面在翻出后才挂载——磁贴随机翻面，步进扫描命中歌词
    // 磁贴的背面窗口再断言）：歌词 1 成功 / 2 失败 / 7 等待，搜索不到
    // 已并入失败，无灰档
    final lyricsTile = find.byKey(const ValueKey('process-tile-歌词'));
    expect(lyricsTile, findsOneWidget);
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
    expect(sawLyricsBack, isTrue, reason: '歌词磁贴一周期内必经随机翻面窗口');
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('1 成功')),
        findsOneWidget);
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('2 失败')),
        findsOneWidget);
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('7 等待')),
        findsOneWidget);
  });

  testWidgets('手机宽度 390：2 列墙无溢出（真机回归）', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpPage(tester);

    // 无渲染异常（2 列原生布局：unit ≈ 167px ≥ 120px，不触发降列）
    expect(tester.takeException(), isNull);
    // 磁贴仍在（2 列不丢片；向量磁贴为 large 默认）
    expect(find.text('提取'), findsOneWidget);
    expect(find.text('向量'), findsOneWidget);
  });

  testWidgets('提取磁贴点入任务详情页', (tester) async {
    await pumpPage(tester);

    // 封面面即身份面：点任务名磁贴本身进入详情
    await tester.tap(find.text('提取'));
    // 配置页无磁贴翻转，pumpAndSettle 安全（与列表测试的定时 pump 区分）
    await tester.pumpAndSettle();

    expect(find.text('提取详情'), findsOneWidget);
    expect(find.text('完成歌'), findsOneWidget);
  });

  testWidgets('失败倒序列表：提取在前补全在后，点击复制日志原文', (tester) async {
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

    // 补全失败（更早）应排在提取失败（更晚）之下
    await pumpPage(tester, enrichFailures: [
      ProcessFailure(
        at: DateTime(2023, 12, 31, 12),
        kind: '歌名·歌词',
        title: '抖动歌',
        detail: 'Failed host lookup: fake.test',
      ),
    ]);

    // 失败列表在磁贴墙下方——懒加载视口外，先滚动到可见
    await tester.scrollUntilVisible(
        find.textContaining('提取 · 失败歌'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 400));
    final extractFailure = find.textContaining('提取 · 失败歌');
    final enrichFailure = find.textContaining('歌名·歌词 · 抖动歌');
    expect(extractFailure, findsOneWidget);
    expect(enrichFailure, findsOneWidget);
    expect(
        tester.getTopLeft(extractFailure).dy,
        lessThan(tester.getTopLeft(enrichFailure).dy),
        reason: '失败列表按时间倒序（新在上）');

    // 点击提取失败行：剪贴板收到 类型 + 歌名 + 日志原文，toast 反馈
    await tester.tap(extractFailure);
    await tester.pump(const Duration(milliseconds: 400));
    expect(copied, hasLength(1));
    expect(copied.single, contains('提取 · 失败歌'));
    expect(copied.single, contains('HTTP 404'));
    expect(find.text('已复制'), findsOneWidget);

    // 排空 toast 2.6s 自动收回的挂起定时器（UI 冒烟纪律）
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 400));
  });
}