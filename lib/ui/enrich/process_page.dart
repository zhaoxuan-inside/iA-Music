/// 歌曲处理子页：提取 / 歌名 / 歌词 / 封面 / 歌手 / 专辑 / 音轨 / 向量
/// 八枚磁贴（Metro 风：三色圆环 + 成功/失败/等待三态数字；逐曲处理中的
/// 磁贴自动反转显示当前曲名），失败倒序列表收尾（点一条复制其失败日志原文）。
///
/// 三态口径：成功=拿到产出；失败=硬失败 ∪ 搜索不到（对用户「没拿到」即
/// 失败，灰档已取消）；其余=等待。全绿只意味全部拿到产出。
/// 唯一入口 = 设置页直达；风格与 Hub 页同基线（PageHeader 固定页头，
/// 无返回钮——返回走系统手势）。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme/design_tokens.dart';
import '../../domain/entities/track.dart';
import '../../state/collect_providers.dart';
import '../../state/enrich_controller.dart';
import '../../state/process_failures.dart';
import '../../state/tile_config.dart';
import '../components/kit/live_tile.dart';
import '../routing/app_routes.dart' show openExtractTasks;
import '../shared/ui_kit.dart';

class ProcessPage extends ConsumerWidget {
  const ProcessPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(collectTasksProvider).value ?? const [];
    final stages =
        ref.watch(enrichStagesProvider).value ?? const <EnrichStage>[];
    final enrich = ref.watch(enrichProvider);
    final failures = ref.watch(processFailuresProvider);
    final done = tasks.where((t) => t.status == CollectStatusCol.done).length;
    final failed =
        tasks.where((t) => t.status == CollectStatusCol.failed).length;

    return Scaffold(
      backgroundColor: IaColors.canvas,
      body: HubPage(
        header: const PageHeader(
          kicker: '后台任务',
          title: '歌曲处理',
          subtitle: '提取 · 歌名 · 歌词 · 封面 · 歌手 · 专辑 · 音轨 · 向量',
        ),
        children: [
          // ── 八枚处理磁贴：全局磁贴规则双面化——封面面=圆环三态数字
          // （数据面），铭牌面=阶段名+正在处理的歌名（身份面）；整贴随机
          // 反转（可定住）、三档尺寸可编辑、底色可自定义。
          TileWall(
            pageId: 'process',
            unitColumns: 4,
            spacing: 8,
            specs: [
              TileSpec(
                tileId: '提取',
                defaultSize: TileSize.small,
                defaultColor: IaColors.raise,
                onTap: tasks.isEmpty ? null : () => openExtractTasks(context),
                cover: (ctx, side, onColor) => _processStatFace(
                  '提取',
                  done: done,
                  failed: failed,
                  total: tasks.length,
                  onColor: onColor,
                  current: [
                    for (final t in tasks)
                      if (t.status == CollectStatusCol.running) t.title,
                  ].firstOrNull,
                  trailing: tasks.isEmpty ? null : '详情›',
                ),
                name: (ctx, side, onColor) => _processDataFace(
                  '提取',
                  done: done,
                  failed: failed,
                  total: tasks.length,
                  side: side,
                  onColor: onColor,
                ),
              ),
              for (final s in stages)
                TileSpec(
                  tileId: s.label,
                  defaultSize: TileSize.small,
                  defaultColor: IaColors.raise,
                  cover: (ctx, side, onColor) => _processStatFace(
                    s.label,
                    done: s.done,
                    failed: s.failed,
                    total: s.total,
                    onColor: onColor,
                    current: enrich.currentTitle,
                  ),
                  name: (ctx, side, onColor) => _processDataFace(
                    s.label,
                    done: s.done,
                    failed: s.failed,
                    total: s.total,
                    side: side,
                    onColor: onColor,
                  ),
                ),
            ],
          ),
          TextButton(
            onPressed: enrich.running
                ? null
                : () => ref.read(enrichProvider.notifier).runOnce(reset: true),
            child: Text(enrich.running ? '运行中…' : '重试全部失败项',
                style: TextStyle(
                    fontSize: 14,
                    color:
                        enrich.running ? IaColors.textLow : null)),
          ),
          // ── 失败倒序列表：类型 + 歌名，点击复制失败日志原文 ──
          for (final f in failures)
            InkWell(
              onTap: () => _copyFailure(context, f),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: IaSpacing.s),
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(
                        fontSize: 14, color: IaColors.textMid),
                    children: [
                      TextSpan(text: f.kind),
                      TextSpan(
                          text: ' · ', style: TextStyle(color: IaColors.textLow)),
                      TextSpan(
                          text: f.title,
                          style: TextStyle(color: IaColors.error)),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 复制失败日志（原文入剪贴板 + WP toast 反馈）。
  void _copyFailure(BuildContext context, ProcessFailure f) {
    final log = f.detail.isEmpty ? '（无日志原文）' : f.detail;
    unawaited(Clipboard.setData(
        ClipboardData(text: '${f.kind} · ${f.title}\n$log')));
    showWpToast(context,
        title: '已复制', message: '${f.kind} · ${f.title} 的失败日志');
  }
}

/// 封面面（数据面）：阶段名 + 三色圆环（绿=成功、红=失败、灰=等待）+
/// 三态实际数字。总盘为空 = 满环绿（无事可做，与阶段实体口径一致）。
Widget _processStatFace(
    String label,
    {required int done,
    required int failed,
    required int total,
    required Color onColor,
    String? current,
    String? trailing}) {
  const okGreen = Color(0xFF60A917);
  final pending = (total - done - failed).clamp(0, total);
  final allGreen = total > 0 && pending == 0 && failed == 0;
  return Container(
    padding: const EdgeInsets.all(IaSpacing.m),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 18,
          child: Row(
            children: [
              Expanded(
                child: Text(
                    current == null || current.isEmpty
                        ? label
                        : '$label：${_truncName(current)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: IaType.semibold,
                        color: onColor.withValues(alpha: 0.85))),
              ),
              if (trailing != null)
                Text(trailing,
                    style: TextStyle(fontSize: 11, color: okGreen)),
            ],
          ),
        ),
        const SizedBox(height: IaSpacing.s),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _TriRing(
              success: total <= 0
                  ? 1.0
                  : (done / total).clamp(0.0, 1.0),
              failed: total <= 0
                  ? 0.0
                  : (failed / total).clamp(0.0, 1.0),
            ),
            const SizedBox(width: IaSpacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _tileStat(okGreen, done, '成功'),
                  _tileStat(
                      failed > 0 && !allGreen
                          ? IaColors.error
                          : onColor.withValues(alpha: 0.4),
                      failed,
                      '失败'),
                  _tileStat(
                      allGreen ? okGreen : onColor.withValues(alpha: 0.4),
                      pending,
                      '等待'),
                ],
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// 铭牌面（数据视图）：同一数据的另一种视图——大字成功数 + 失败/等待
/// 辅助行 + 成功占比细线。阶段名小字置顶锚定身份。
Widget _processDataFace(String label,
    {required int done,
    required int failed,
    required int total,
    required double side,
    required Color onColor}) {
  final pending = (total - done - failed).clamp(0, total);
  final frac = total <= 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
  return Container(
    padding: const EdgeInsets.all(IaSpacing.l),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12.5,
                fontWeight: IaType.semibold,
                color: onColor.withValues(alpha: 0.85))),
        const SizedBox(height: IaSpacing.xs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text('$done',
                style: TextStyle(
                    fontSize: side > 260 ? 56 : 40,
                    height: 1,
                    fontWeight: IaType.light,
                    color: onColor,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(width: IaSpacing.xs),
            Text(' 成功',
                style: TextStyle(
                    fontSize: 12.5, color: onColor.withValues(alpha: 0.7))),
          ],
        ),
        const SizedBox(height: IaSpacing.xs),
        Text('失败 $failed · 等待 $pending',
            style: TextStyle(
                fontSize: 11.5, color: onColor.withValues(alpha: 0.55))),
        const SizedBox(height: IaSpacing.s),
        // 成功占比细线
        Container(
          height: 2,
          color: onColor.withValues(alpha: 0.18),
          alignment: Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: frac,
            child: Container(color: const Color(0xFF60A917)),
          ),
        ),
      ],
    ),
  );
}

/// 歌名最多 7 个字符，超出以 ... 代替。
String _truncName(String t) => t.length <= 7 ? t : '${t.substring(0, 7)}...';

/// 单态数字行：数值 + 量词（等宽数字对齐三行）。
Widget _tileStat(Color color, int n, String label) {
  return Text.rich(
    TextSpan(children: [
      TextSpan(
          text: '$n',
          style: TextStyle(
              fontSize: 13.5,
              fontWeight: IaType.semibold,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()])),
      TextSpan(
          text: ' $label',
          style: TextStyle(
              fontSize: 10.5, color: color.withValues(alpha: 0.45))),
    ]),
    maxLines: 1,
  );
}

/// 三色圆环：灰轨=等待；绿弧自 12 点顺时针=成功；红弧自 12 点逆时针=失败
/// （与原三态条「成功左行 / 失败右行」同语义镜像）。段宽 250ms 缓动。
class _TriRing extends StatelessWidget {
  const _TriRing({required this.success, required this.failed});

  final double success;
  final double failed;

  @override
  Widget build(BuildContext context) {
    const side = 40.0;
    return SizedBox(
      width: side,
      height: side,
      child: Stack(children: [
        CustomPaint(
            size: const Size.square(side),
            painter: _RingArcPainter(
                color: IaColors.hairlineStrong, sweep: 1.0)),
        TweenAnimationBuilder<double>(
          tween: Tween(end: failed.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => CustomPaint(
              size: const Size.square(side),
              painter: _RingArcPainter(color: IaColors.error, sweep: -v)),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(end: success.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => CustomPaint(
              size: const Size.square(side),
              painter: _RingArcPainter(
                  color: const Color(0xFF60A917), sweep: v)),
        ),
      ]),
    );
  }
}

/// 单色弧段画笔：sweep ∈ [-1, 1]，正值顺时针、负值逆时针，起点 12 点。
class _RingArcPainter extends CustomPainter {
  const _RingArcPainter({required this.color, required this.sweep});

  final Color color;
  final double sweep;

  @override
  void paint(Canvas canvas, Size size) {
    if (sweep == 0) {
      return;
    }
    const stroke = 5.0;
    final rect = Rect.fromLTWH(
        stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    canvas.drawArc(
        rect,
        -math.pi / 2,
        sweep * 2 * math.pi,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.butt);
  }

  @override
  bool shouldRepaint(_RingArcPainter old) =>
      old.color != color || old.sweep != sweep;
}
