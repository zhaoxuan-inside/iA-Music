/// 歌曲处理子页：提取 / 歌名 / 歌词 / 封面 / 歌手 / 专辑 / 音轨 / 向量
/// 九枚磁贴（点击进阶段详情页）。
///
/// 磁贴双面（1.0.5 纯饱和色 + 简洁语义字符 Logo；
/// 轮次汇总/中断原因属日志，归口关于页日志模块，业务磁贴不显示）：
/// · 封面面（常显）= 任务身份：每任务专属饱和色 + 简洁语义字符 + 任务名；
/// · 进度面（换出）= 真实进度，**按档位显示不同数据**（用好更大的磁贴）：
///   - 小正方形：只显示 当前处理歌名 + 成功/失败/等待 数量（不画环）；
///   - 长方形：三态环形图 + 数字 + 当前歌名；
///   - 大正方形：更大的环形图 + 数字 + 当前歌名。
/// 进度面深灰面板 #161616 与全部固定色——黑夜/白天双态同样可读。
///
/// 三态口径：成功=拿到产出；失败=硬失败 ∪ 搜索不到（对用户「没拿到」即
/// 失败，灰档已取消）；其余=等待。全绿只意味全部拿到产出。
/// 唯一入口 = 设置页直达；返回走系统手势。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../../abstract/models/track.dart';
import '../collect/collect_state.dart';
import 'enrich_state.dart';
import '../shared/tile_config.dart';
import '../../ui-base/widgets/tile/live_tile.dart';
import '../shared/tile_wall_connected.dart';
import '../../app/app_routes.dart' show openExtractTasks;
import '../../ui-base/ui_kit.dart';
import 'stage_detail_page.dart';

/// 任务视觉档案：专属饱和色 + 简洁语义字符（封面面身份锚定）。
class _TaskSkin {
  const _TaskSkin(this.color, this.icon);

  final Color color;
  final IconData icon;
}

const _extractSkin = _TaskSkin(Color(0xFFFA6800), Icons.download_outlined);

/// 阶段任务皮肤（键 = 阶段名，与 DAO 口径一致）；未登记的标签回退钢灰。
const _stageSkins = <String, _TaskSkin>{
  '歌名': _TaskSkin(Color(0xFF1BA1E2), Icons.music_note_outlined),
  '歌词': _TaskSkin(Color(0xFFAA00FF), Icons.lyrics_outlined),
  '封面': _TaskSkin(Color(0xFF00ABA9), Icons.image_outlined),
  '歌手': _TaskSkin(Color(0xFFF472D0), Icons.person_outline),
  '专辑': _TaskSkin(Color(0xFF6A00FF), Icons.album_outlined),
  '音轨': _TaskSkin(Color(0xFF60A917), Icons.format_list_numbered),
  // 原「向量」拆分为两枚表征磁贴：词域（宿主纯计算）/ 声学（TFLite）。
  '歌词表征': _TaskSkin(Color(0xFFB4009E), Icons.auto_awesome_outlined),
  '歌曲表征': _TaskSkin(Color(0xFF647687), Icons.graphic_eq),
};

const _fallbackSkin = _TaskSkin(Color(0xFF647687), Icons.extension_outlined);

/// 进度面三态色（随亮/暗态自动适配，保证双态对比度）。
Color _progressPanel(BuildContext context) =>
    context.ia.brightness == IaBrightness.light
        ? const Color(0xFFF3F3F3)
        : const Color(0xFF161616);
Color _statDoneColor(BuildContext context) =>
    context.ia.brightness == IaBrightness.light
        ? const Color(0xFF3E8E14)
        : const Color(0xFF7CCB4E);
Color _statFailedColor(BuildContext context) => context.ia.error;

class ProcessPage extends ConsumerWidget {
  const ProcessPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(collectTasksProvider).value ?? const [];
    final stages =
        ref.watch(enrichStagesProvider).value ?? const <EnrichStage>[];
    final enrich = ref.watch(enrichProvider);
    final pageCfg = ref.watch(tileConfigProvider).value?['process'] ?? const {};
    bool isHidden(String id) => pageCfg[id]?.hidden == true;
    final hiddenIds = <String>[
      if (isHidden('提取')) '提取',
      for (final s in stages)
        if (s.label != '音轨' && isHidden(s.label)) s.label,
    ];
    final done = tasks.where((t) => t.status == CollectStatusCol.done).length;
    final failed =
        tasks.where((t) => t.status == CollectStatusCol.failed).length;
    final runningTask = [
      for (final t in tasks)
        if (t.status == CollectStatusCol.running) t.title,
    ].firstOrNull;

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: HubPage(
        header: const PageHeader(
          kicker: '设置',
          title: '歌曲处理',
        ),
        children: [
          // ── 九枚处理磁贴：封面面=任务身份（专属色+主图形+TASK 小标，
          // 暗态降饱和——歌曲处理墙专属封面保留）；数据面按形状带展示
          // 不同数据（小=当前歌+三态数字、宽=环形图+数字+当前歌、
          // 大=更大环形+数字）；点击进阶段详情页；编辑态 ×=内容级删除
          // （提取=清任务记录 / 表征=清对应向量，重跑补全即重算）。
          TileWall(
            pageId: 'process',
            spacing: 8,
            specs: [
              TileSpec(
                tileId: 'add',
                defaultColor: context.ia.canvas,
                onTap: () => _restoreRemovedTiles(context, ref, hiddenIds),
                covers: [
                  (ctx, side, onColor) => Stack(
                    children: [
                      Container(
                        decoration: BoxDecoration(
                            border: Border.all(color: context.ia.hairlineStrong)),
                        alignment: Alignment.center,
                        child: Icon(Icons.add,
                            size: side > 120 ? 34 : 26,
                            color: Theme.of(ctx).extension<IaPalette>()!.accent),
                      ),
                      Positioned(
                        left: IaSpacing.m,
                        bottom: IaSpacing.m,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('添加',
                                style: TextStyle(
                                    fontSize: side > 120 ? 14 : 12,
                                    color: onColor)),
                            if (side > 120)
                              Text(
                                  hiddenIds.isEmpty
                                      ? '全部已在列'
                                      : '${hiddenIds.length} 项可恢复',
                                  style: TextStyle(
                                      fontSize: 11, color: context.ia.textLow)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
                name: (ctx, side, onColor) => _addProcessInfoFace(
                    ctx, hiddenCount: hiddenIds.length, side: side, onColor: onColor),
                infoWide: (ctx, side, onColor) => _addProcessInfoFace(
                    ctx, hiddenCount: hiddenIds.length, side: side, onColor: onColor),
                infoTall: (ctx, side, onColor) => _addProcessInfoFace(
                    ctx, hiddenCount: hiddenIds.length, side: side, onColor: onColor),
                infoLarge: (ctx, side, onColor) => _addProcessInfoFace(
                    ctx, hiddenCount: hiddenIds.length, side: side, onColor: onColor, large: true),
              ),
              if (!isHidden('提取'))
                TileSpec(
                  tileId: '提取',
                  defaultW: 2,
                  defaultH: 1,
                  defaultColor: _extractSkin.color,
                  onTap: () => openExtractTasks(context),
                  onDelete: () => _confirmRemoveTile(context, ref, '提取'),
                  covers: [
                    (ctx, side, onColor) => _processCoverFace(
                      label: stageDisplayName('提取'),
                      skin: _extractSkin,
                      kicker: '',
                      side: side,
                    ),
                  ],
                  name: (ctx, side, onColor) => _processProgressFace(
                    context: ctx,
                    label: stageDisplayName('提取'),
                    skin: _extractSkin,
                    done: done,
                    failed: failed,
                    total: tasks.length,
                    current: runningTask,
                    band: TileBand.small,
                  ),
                  infoWide: (ctx, side, onColor) => _processProgressFace(
                    context: ctx,
                    label: stageDisplayName('提取'),
                    skin: _extractSkin,
                    done: done,
                    failed: failed,
                    total: tasks.length,
                    current: runningTask,
                    band: TileBand.wide,
                  ),
                  infoTall: (ctx, side, onColor) => _processProgressFace(
                    context: ctx,
                    label: stageDisplayName('提取'),
                    skin: _extractSkin,
                    done: done,
                    failed: failed,
                    total: tasks.length,
                    current: runningTask,
                    band: TileBand.tall,
                  ),
                  infoLarge: (ctx, side, onColor) => _processProgressFace(
                    context: ctx,
                    label: stageDisplayName('提取'),
                    skin: _extractSkin,
                    done: done,
                    failed: failed,
                    total: tasks.length,
                    current: runningTask,
                    band: TileBand.large,
                  ),
                ),
              for (final (i, s) in stages.where((s) => s.label != '音轨').indexed)
                if (!isHidden(s.label))
                  TileSpec(
                    tileId: s.label,
                    // 形状分档：歌曲表征用大正方形（最大工作量的阶段给最全
                    // 的数据视图），其余小正方形。
                    defaultW: s.label == '歌曲表征' ? 2 : 1,
                    defaultH: s.label == '歌曲表征' ? 2 : 1,
                    defaultColor: (_stageSkins[s.label] ?? _fallbackSkin).color,
                    // 点击进阶段详情页（看当前处理进度；歌曲表征详情含模型配置）
                    onTap: () => Navigator.of(context).push(zuneRoute<void>(
                        builder: (_) => StageDetailPage(stage: s.label))),
                    onDelete: () => _confirmRemoveTile(context, ref, s.label),
                    covers: [
                      (ctx, side, onColor) => _processCoverFace(
                        label: stageDisplayName(s.label),
                        skin: _stageSkins[s.label] ?? _fallbackSkin,
                        kicker: '',
                        side: side,
                      ),
                    ],
                    name: (ctx, side, onColor) => _processProgressFace(
                      context: ctx,
                      label: stageDisplayName(s.label),
                      skin: _stageSkins[s.label] ?? _fallbackSkin,
                      done: s.done,
                      failed: s.failed,
                      total: s.total,
                      current: enrich.stageCurrent[s.label],
                      band: TileBand.small,
                    ),
                    infoWide: (ctx, side, onColor) => _processProgressFace(
                      context: ctx,
                      label: stageDisplayName(s.label),
                      skin: _stageSkins[s.label] ?? _fallbackSkin,
                      done: s.done,
                      failed: s.failed,
                      total: s.total,
                      current: enrich.stageCurrent[s.label],
                      band: TileBand.wide,
                    ),
                    infoTall: (ctx, side, onColor) => _processProgressFace(
                      context: ctx,
                      label: stageDisplayName(s.label),
                      skin: _stageSkins[s.label] ?? _fallbackSkin,
                      done: s.done,
                      failed: s.failed,
                      total: s.total,
                      current: enrich.stageCurrent[s.label],
                      band: TileBand.tall,
                    ),
                    infoLarge: (ctx, side, onColor) => _processProgressFace(
                      context: ctx,
                      label: stageDisplayName(s.label),
                      skin: _stageSkins[s.label] ?? _fallbackSkin,
                      done: s.done,
                      failed: s.failed,
                      total: s.total,
                      current: enrich.stageCurrent[s.label],
                      band: TileBand.large,
                    ),
                  ),
            ],
          ),
        ],
      ),
    );
  }

  /// 编辑态 ×：从歌曲处理页移除磁贴（可随时通过「添加」磁贴恢复）。
  Future<void> _confirmRemoveTile(
      BuildContext context, WidgetRef ref, String tileId) async {
    final name = stageDisplayName(tileId);
    final ok = await _confirm(
        context, '移除「$name」', '移除后可随时从「添加」中恢复。',
        actionLabel: '移除');
    if (!ok) {
      return;
    }
    await setTileConfig(ref, pageId: 'process', tileId: tileId, hidden: true);
    if (context.mounted) {
      showWpToast(context, title: '歌曲处理', message: '已移除「$name」，可在「添加」中恢复');
    }
  }

  /// 点击「添加」磁贴：列出被移除的歌曲处理磁贴供重新添加。
  void _restoreRemovedTiles(
      BuildContext context, WidgetRef ref, List<String> hiddenIds) {
    if (hiddenIds.isEmpty) {
      showWpToast(context, title: '歌曲处理', message: '全部处理项都在列表中');
      return;
    }
    showWpMenu(context, title: '添加处理项', items: [
      for (final id in hiddenIds)
        (
          '添加「${stageDisplayName(id)}」',
          () => setTileConfig(ref, pageId: 'process', tileId: id, hidden: false),
        ),
    ]);
  }

  Widget _addProcessInfoFace(
    BuildContext ctx, {
    required int hiddenCount,
    required double side,
    required Color onColor,
    bool large = false,
  }) {
    final big = large || side > 120;
    return Container(
      decoration: BoxDecoration(
          border: Border.all(color: ctx.ia.hairlineStrong)),
      padding: EdgeInsets.all(big ? IaSpacing.l : IaSpacing.m),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('添加',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: IaType.semibold,
                  letterSpacing: 1.8,
                  color: Theme.of(ctx).extension<IaPalette>()!.accent)),
          SizedBox(height: big ? IaSpacing.s : IaSpacing.xs),
          Text(
              hiddenCount == 0
                  ? '全部已添加'
                  : '恢复已移除项',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: large ? 19 : (big ? 15 : 12.5),
                  height: 1.25,
                  fontWeight: IaType.light,
                  color: onColor)),
          const SizedBox(height: IaSpacing.xs),
          Text(
              hiddenCount == 0
                  ? '移除任意卡片后可在此恢复'
                  : '有 $hiddenCount 项可恢复',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: big ? 11.5 : 10,
                  height: 1.35,
                  color: ctx.ia.textLow)),
        ],
      ),
    );
  }

  Future<bool> _confirm(BuildContext context, String title, String body,
      {String actionLabel = '删除'}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.ia.panel,
        shape: const RoundedRectangleBorder(),
        title: Text(title,
            style: TextStyle(
                fontSize: 19,
                fontWeight: IaType.light,
                color: context.ia.textHi)),
        content: Text(body,
            style: TextStyle(
                fontSize: 14.5, height: 1.5, color: context.ia.textMid)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: context.ia.textLow)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(actionLabel,
                style: TextStyle(
                    color: Theme.of(ctx).extension<IaPalette>()!.accent)),
          ),
        ],
      ),
    );
    return ok == true;
  }
}

/// 封面面（常显）：复用全局 [TileCoverFace]（纯饱和色 + 扁平矢量图标）。
Widget _processCoverFace({
  required String label,
  required _TaskSkin skin,
  required String kicker,
  required double side,
}) =>
    TileCoverFace(
      title: label,
      color: skin.color,
      glyph: skin.icon,
      showWatermark: false,
      kicker: kicker.isEmpty ? null : kicker,
    );

/// 进度面（换出）：深灰固定面板 + 任务色小标 + **按档位分档的数据视图**：
/// * 小（1×1）：只显示三态数字 + 底部当前歌名——一格之躯不放环形图；
/// * 长（2×1）：三态环形图（环心无字）+ 三态数字 + 当前歌名；
/// * 大（2×2）：更大的环形图 + 三态数字 + 当前歌名。
/// 全部固定色，黑夜/白天双态同样可读。
/// （轮次汇总/中断原因属于日志——归口关于页日志模块，业务磁贴不显示。）
Widget _processProgressFace({
  required BuildContext context,
  required String label,
  required _TaskSkin skin,
  required int done,
  required int failed,
  required int total,
  required String? current,
  required TileBand band,
}) {
  final wait = (total - done - failed).clamp(0, total);
  final idle = current == null || current.isEmpty;
  final ringSide = band == TileBand.large ? 96.0 : 64.0;

  Widget statsColumn({double valueSize = 13.5, double labelSize = 10}) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _statRow(done, '成功', _statDoneColor(context), valueSize, labelSize),
          _statRow(failed, '失败', _statFailedColor(context), valueSize, labelSize),
          _statRow(wait, '等待', context.ia.textMid, valueSize, labelSize),
        ],
      );

  return Container(
    color: _progressPanel(context),
    padding: EdgeInsets.fromLTRB(12, band == TileBand.small ? 7 : 10, 12,
        band == TileBand.small ? 9 : 12),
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
          child: switch (band) {
            // ── 小正方形：只显示 三态数字 + 当前歌名（与长/大同一条
            // 左轨：数字左对齐、垂直居中，不留中央悬浮块）──
            TileBand.small => Align(
                alignment: Alignment.centerLeft,
                child: statsColumn(valueSize: 14, labelSize: 10.5),
              ),
            // ── 竖长条 (1×2)：环形图在上 + 三态数字在下（适配窄宽高条）──
            TileBand.tall => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: ringSide,
                    height: ringSide,
                    child: _TriRing(
                      success:
                          total <= 0 ? 1.0 : (done / total).clamp(0.0, 1.0),
                      failed:
                          total <= 0 ? 0.0 : (failed / total).clamp(0.0, 1.0),
                      side: ringSide,
                    ),
                  ),
                  const SizedBox(height: IaSpacing.m),
                  statsColumn(valueSize: 14, labelSize: 10.5),
                ],
              ),
            // ── 宽 (2×1)/大正方形 (2×2)：环形图 + 数字 ──
            _ => Row(
                children: [
                  SizedBox(
                    width: ringSide,
                    height: ringSide,
                    child: _TriRing(
                      success:
                          total <= 0 ? 1.0 : (done / total).clamp(0.0, 1.0),
                      failed:
                          total <= 0 ? 0.0 : (failed / total).clamp(0.0, 1.0),
                      side: ringSide,
                    ),
                  ),
                  SizedBox(width: band == TileBand.large ? IaSpacing.l : 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        statsColumn(
                            valueSize: band == TileBand.large ? 16 : 13.5,
                            labelSize: band == TileBand.large ? 11.5 : 10),
                      ],
                    ),
                  ),
                ],
              ),
          },
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.ia.hairline)),
          ),
          child: Text(
            idle ? '空闲 · 无进行中任务' : '正在处理 · ${_truncName(current)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: band == TileBand.small ? 10.5 : 11.5,
                color: idle ? context.ia.textLow : context.ia.textHi),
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
                color: context.ia.hairlineStrong, sweep: 1.0, stroke: stroke)),
        TweenAnimationBuilder<double>(
          tween: Tween(end: failed.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
          builder: (_, v, _) => CustomPaint(
              size: Size.square(side),
              painter: _RingArcPainter(
                  color: context.ia.error, sweep: -v, stroke: stroke)),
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
