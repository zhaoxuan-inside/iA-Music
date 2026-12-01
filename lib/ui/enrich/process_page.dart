/// 歌曲处理子页：提取 / 歌名 / 歌词 / 封面 / 歌手 / 专辑 / 音轨 / 向量
/// 八枚磁贴，失败倒序列表收尾（点一条复制其失败日志原文）。
///
/// 磁贴双面（2026-11 重设计定稿 + 2026-11-30 分档内容修订）：
/// · 封面面（常显）= 任务身份：每任务专属饱和色 + 主图形 + 任务名——
///   「颜色即身份」，一眼分辨八个任务；**暗态降饱和**（黑夜模式下饱和
///   色块过于突兀，按外观模式把底色降饱和略降亮度，白天保持原色）。
/// · 进度面（换出）= 真实进度，**按档位显示不同数据**（用好更大的磁贴）：
///   - 小正方形：只显示 当前处理歌名 + 成功/失败/等待 数量（不画环）；
///   - 长方形：三态环形图 + 数字 + 当前歌名；
///   - 大正方形：更大的环形图 + 数字 + 当前歌名 + 中断原因。
/// 进度面深灰面板 #161616 与全部固定色——黑夜/白天双态同样可读。
///
/// 三态口径：成功=拿到产出；失败=硬失败 ∪ 搜索不到（对用户「没拿到」即
/// 失败，灰档已取消）；其余=等待。全绿只意味全部拿到产出。
/// 唯一入口 = 设置页直达；返回走系统手势。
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

/// 任务视觉档案：专属饱和色 + 主图形（封面面身份锚定）。
class _TaskSkin {
  const _TaskSkin(this.color, this.icon);

  final Color color;
  final IconData icon;
}

const _extractSkin = _TaskSkin(Color(0xFFFA6800), Icons.download_rounded);

/// 阶段任务皮肤（键 = 阶段名，与 DAO 口径一致）；未登记的标签回退钢灰。
const _stageSkins = <String, _TaskSkin>{
  '歌名': _TaskSkin(Color(0xFF1BA1E2), Icons.music_note),
  '歌词': _TaskSkin(Color(0xFFAA00FF), Icons.subject),
  '封面': _TaskSkin(Color(0xFF00ABA9), Icons.image_outlined),
  '歌手': _TaskSkin(Color(0xFFF472D0), Icons.person_outline),
  '专辑': _TaskSkin(Color(0xFF6A00FF), Icons.album),
  '音轨': _TaskSkin(Color(0xFF60A917), Icons.numbers),
  '向量': _TaskSkin(Color(0xFF647687), Icons.scatter_plot),
};

const _fallbackSkin = _TaskSkin(Color(0xFF647687), Icons.extension_outlined);

/// 进度面固定面板与三态色（双态恒定的常量，不读外观令牌）。
const _progressPanel = Color(0xFF161616);
const _statDoneColor = Color(0xFF7CCB4E);
const _statFailedColor = Color(0xFFFF6B54);

/// 封面底色的外观模式适配：暗态降饱和（×0.55）略降亮度（×0.82）——
/// 黑夜模式下满饱和色块过于扎眼；白天模式保持原饱和色。
Color _faceColor(Color base) {
  if (IaColors.mode != IaBrightness.dark) {
    return base;
  }
  final hsl = HSLColor.fromColor(base);
  return hsl
      .withSaturation((hsl.saturation * 0.55).clamp(0.0, 1.0))
      .withLightness((hsl.lightness * 0.82).clamp(0.0, 1.0))
      .toColor();
}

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
    final runningTask = [
      for (final t in tasks)
        if (t.status == CollectStatusCol.running) t.title,
    ].firstOrNull;

    return Scaffold(
      backgroundColor: IaColors.canvas,
      body: HubPage(
        header: const PageHeader(
          kicker: '后台任务',
          title: '歌曲处理',
          subtitle: '提取 · 歌名 · 歌词 · 封面 · 歌手 · 专辑 · 音轨 · 向量',
        ),
        children: [
          // ── 八枚处理磁贴：封面面=任务身份（专属色+主图形+任务名，
          // 暗态降饱和），进度面按档位显示不同数据（小=当前歌+三态数字、
          // 长=环形图+数字+当前歌、大=更大环形+数字+当前歌+中断原因）；
          // 排版语言与歌单/插件墙一致（unitColumns 2）。
          TileWall(
            pageId: 'process',
            unitColumns: 2,
            spacing: 8,
            specs: [
              TileSpec(
                tileId: '提取',
                defaultSize: TileSize.wide,
                defaultColor: _extractSkin.color,
                onTap: tasks.isEmpty ? null : () => openExtractTasks(context),
                cover: (ctx, side, onColor, size) => _processCoverFace(
                  label: '提取',
                  skin: _extractSkin,
                  kicker: 'TASK 01',
                  side: side,
                ),
                name: (ctx, side, onColor, size) => _processProgressFace(
                  label: '提取',
                  skin: _extractSkin,
                  done: done,
                  failed: failed,
                  total: tasks.length,
                  current: runningTask,
                  size: size,
                  summary: '',
                ),
              ),
              for (final (i, s) in stages.indexed)
                TileSpec(
                  tileId: s.label,
                  // 三档分档示范：向量用大正方形（最大工作量的阶段给最全
                  // 的数据视图），提取长方形，其余小正方形。
                  defaultSize: s.label == '向量'
                      ? TileSize.large
                      : s.label == '歌名'
                          ? TileSize.wide
                          : TileSize.small,
                  defaultColor: (_stageSkins[s.label] ?? _fallbackSkin).color,
                  cover: (ctx, side, onColor, size) => _processCoverFace(
                    label: s.label,
                    skin: _stageSkins[s.label] ?? _fallbackSkin,
                    kicker: 'TASK ${(i + 2).toString().padLeft(2, '0')}',
                    side: side,
                  ),
                  name: (ctx, side, onColor, size) => _processProgressFace(
                    label: s.label,
                    skin: _stageSkins[s.label] ?? _fallbackSkin,
                    done: s.done,
                    failed: s.failed,
                    total: s.total,
                    current: enrich.stageCurrent[s.label],
                    size: size,
                    summary: enrich.lastSummary,
                  ),
                ),
            ],
          ),
          // ── 轮次汇总（含中断原因——向量停在模型不可用这类「为什么没
          // 进度」的诚实答案，此前只进日志不上屏）──
          if (enrich.lastSummary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: IaSpacing.xs),
              child: Text(enrich.lastSummary,
                  style: TextStyle(fontSize: 12.5, color: IaColors.textMid)),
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

/// 封面面（常显）：任务身份——专属饱和底色（暗态降饱和）+ 右下角淡化
/// 出血大图形 + 左上 TASK 0x 小标与白描线主图形 + 左下任务名大字。
Widget _processCoverFace({
  required String label,
  required _TaskSkin skin,
  required String kicker,
  required double side,
}) {
  final base = _faceColor(skin.color);
  return Container(
    color: base,
    child: Stack(
      children: [
        Positioned(
          right: -side * 0.08,
          bottom: -side * 0.08,
          child: Icon(skin.icon,
              size: side * 0.62,
              color: Colors.white.withValues(alpha: 0.28)),
        ),
        Positioned(
          left: 12,
          top: 10,
          child: Text(kicker,
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2,
                  color: Colors.white.withValues(alpha: 0.72))),
        ),
        Positioned(
          left: 14,
          top: side * 0.2,
          child: Icon(skin.icon, size: side > 200 ? 56 : 44, color: Colors.white),
        ),
        Positioned(
          left: 12,
          bottom: 10,
          child: Text(label,
              style: TextStyle(
                  fontSize: side > 200 ? 26 : 21,
                  fontWeight: FontWeight.w300,
                  letterSpacing: 1,
                  color: Colors.white)),
        ),
      ],
    ),
  );
}

/// 进度面（换出）：深灰固定面板 + 任务色小标 + **按档位分档的数据视图**：
/// * 小（1×1）：只显示三态数字 + 底部当前歌名——一格之躯不放环形图；
/// * 长（2×1）：三态环形图（环心 n/总数）+ 数字 + 当前歌名；
/// * 大（2×2）：更大的环形图 + 数字 + 当前歌名 + 中断原因（空闲显示
///   占位）——最大档放最全的数据视图。
/// 全部固定色，黑夜/白天双态同样可读。
Widget _processProgressFace({
  required String label,
  required _TaskSkin skin,
  required int done,
  required int failed,
  required int total,
  required String? current,
  required TileSize size,
  required String summary,
}) {
  final wait = (total - done - failed).clamp(0, total);
  final idle = current == null || current.isEmpty;
  final ringSide = switch (size) {
    TileSize.large => 96.0,
    _ => 64.0,
  };

  Widget statsColumn({double valueSize = 13.5, double labelSize = 10}) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statRow(done, '成功', _statDoneColor, valueSize, labelSize),
          _statRow(failed, '失败', _statFailedColor, valueSize, labelSize),
          _statRow(wait, '等待', Colors.white.withValues(alpha: 0.75),
              valueSize, labelSize),
        ],
      );

  return Container(
    color: _progressPanel,
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label · 进度',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.5,
                color: skin.color)),
        Expanded(
          child: switch (size) {
            // ── 小正方形：只显示 三态数字 + 当前歌名（与长/大同一条
            // 左轨：数字左对齐、垂直居中，不留中央悬浮块）──
            TileSize.small => Align(
                alignment: Alignment.centerLeft,
                child: statsColumn(valueSize: 14, labelSize: 10.5),
              ),
            // ── 长/大正方形：环形图 + 数字 ──
            _ => Row(
                children: [
                  SizedBox(
                    width: ringSide,
                    height: ringSide,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        _TriRing(
                          success: total <= 0
                              ? 1.0
                              : (done / total).clamp(0.0, 1.0),
                          failed: total <= 0
                              ? 0.0
                              : (failed / total).clamp(0.0, 1.0),
                          side: ringSide,
                        ),
                        Text.rich(
                          TextSpan(
                            text: '$done',
                            style: TextStyle(
                                fontSize: size == TileSize.large ? 24 : 17,
                                fontWeight: FontWeight.w300,
                                color: Colors.white,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ]),
                            children: [
                              TextSpan(
                                  text: ' /$total',
                                  style: TextStyle(
                                      fontSize:
                                          size == TileSize.large ? 11 : 8.5,
                                      color: Colors.white
                                          .withValues(alpha: 0.5))),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                      width: size == TileSize.large ? IaSpacing.l : 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        statsColumn(
                            valueSize: size == TileSize.large ? 16 : 13.5,
                            labelSize: size == TileSize.large ? 11.5 : 10),
                        if (size == TileSize.large && summary.isNotEmpty) ...[
                          const SizedBox(height: IaSpacing.s),
                          Text(summary,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.white
                                      .withValues(alpha: 0.55))),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
          },
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.only(top: 7),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0x1FFFFFFF))),
          ),
          child: Text(
            idle ? '空闲 · 无进行中任务' : '正在处理 · ${_truncName(current)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                color: idle
                    ? Colors.white.withValues(alpha: 0.38)
                    : Colors.white.withValues(alpha: 0.85)),
          ),
        ),
      ],
    ),
  );
}

/// 单态数字行：数值 + 量词（同一 Text.rich 保证「n 状态」整体语义）。
Widget _statRow(int n, String label, Color color,
    [double valueSize = 13.5, double labelSize = 10]) {
  return Text.rich(
    TextSpan(children: [
      TextSpan(
          text: '$n',
          style: TextStyle(
              fontSize: valueSize,
              fontWeight: FontWeight.w600,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()])),
      TextSpan(
          text: ' $label',
          style:
              TextStyle(fontSize: labelSize, color: color.withValues(alpha: 0.55))),
    ]),
    maxLines: 1,
  );
}

/// 歌名最多 7 个字符，超出以 ... 代替。
String _truncName(String t) => t.length <= 7 ? t : '${t.substring(0, 7)}...';

/// 三色圆环：灰轨=等待；绿弧自 12 点顺时针=成功；红弧自 12 点逆时针=失败
/// （与原三态条「成功左行 / 失败右行」同语义镜像）。段宽 250ms 缓动。
/// 环径随磁贴档位放大（大正方形 96px），描边按环径等比。
class _TriRing extends StatelessWidget {
  const _TriRing(
      {required this.success, required this.failed, required this.side});

  final double success;
  final double failed;

  final double side;

  @override
  Widget build(BuildContext context) {
    final side = this.side;
    final stroke = side >= 96 ? 7.0 : 5.0;
    return SizedBox(
      width: side,
      height: side,
      child: Stack(children: [
        CustomPaint(
            size: Size.square(side),
            painter: _RingArcPainter(
                color: IaColors.hairlineStrong, sweep: 1.0, stroke: stroke)),
        TweenAnimationBuilder<double>(
          tween: Tween(end: failed.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => CustomPaint(
              size: Size.square(side),
              painter: _RingArcPainter(
                  color: IaColors.error, sweep: -v, stroke: stroke)),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(end: success.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => CustomPaint(
              size: Size.square(side),
              painter: _RingArcPainter(
                  color: const Color(0xFF60A917),
                  sweep: v,
                  stroke: stroke)),
        ),
      ]),
    );
  }
}

/// 单色弧段画笔：sweep ∈ [-1, 1]，正值顺时针、负值逆时针，起点 12 点。
class _RingArcPainter extends CustomPainter {
  const _RingArcPainter(
      {required this.color, required this.sweep, this.stroke = 5.0});

  final Color color;
  final double sweep;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    if (sweep == 0) {
      return;
    }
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
      old.color != color || old.sweep != sweep || old.stroke != stroke;
}
