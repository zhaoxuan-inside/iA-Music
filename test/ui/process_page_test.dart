/// 歌曲处理页冒烟：磁贴网格两行排布 + 三态数字 + 提取磁贴点入详情页 +
/// 失败列表复制日志。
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

/// 四阶段口径与 DAO 一致（歌名/歌词/封面/歌手），三态：成功/失败/等待。
const _stages = [
  EnrichStage('歌名', 2, 1, 10),
  EnrichStage('歌词', 1, 2, 10),
  EnrichStage('封面', 5, 0, 10),
  EnrichStage('歌手', 1, 0, 10),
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

  testWidgets('八枚磁贴两行排布，三态数字与灰档取消口径', (tester) async {
    await pumpPage(tester);

    // 全部标签在位（八枚磁贴：提取 + 七阶段）
    for (final label in ['提取', '歌名', '歌词', '封面', '歌手']) {
      expect(find.text(label), findsOneWidget, reason: '$label 磁贴在位');
    }

    // 两行排布：第一行（提取/歌名/歌词/封面）同顶，第二行（歌手…）更低
    double topOf(String label) => tester.getTopLeft(find.text(label)).dy;
    final row1 = topOf('提取');
    expect(topOf('歌名'), row1, reason: '提取/歌名同行');
    expect(topOf('歌词'), row1, reason: '歌词同行');
    expect(topOf('封面'), row1, reason: '封面同行');
    expect(topOf('歌手'), greaterThan(row1), reason: '歌手在第二行');

    // 三态数字（文本为「n 状态」）：歌词磁贴 成功1 失败2 等待7——
    // 搜索不到已并入失败，无灰档
    final lyricsTile = find.byKey(const ValueKey('process-tile-歌词'));
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('1 成功')),
        findsOneWidget);
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('2 失败')),
        findsOneWidget);
    expect(find.descendant(of: lyricsTile, matching: find.textContaining('7 等待')),
        findsOneWidget);

    // 提取磁贴（3 任务：1 完成 1 失败 1 等待）+ 详情角标
    final extractTile = find.byKey(const ValueKey('process-tile-提取'));
    expect(find.descendant(of: extractTile, matching: find.text('详情›')),
        findsOneWidget);
    expect(find.descendant(of: extractTile, matching: find.textContaining('1 失败')),
        findsOneWidget);
  });

  testWidgets('提取磁贴点入任务详情页', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('详情›'));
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