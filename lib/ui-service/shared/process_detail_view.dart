/// 歌曲处理统一详情页视图：「提取」与 8 个补全阶段共用同一布局与交互骨架。
///
/// * 顶部：当前处理情况（三态计数 + 当前处理 + 总体进度条 + 批量 开始/暂停/重试/删除 + 查看日志）；
/// * 中部（可选）：阶段专属配置（如歌曲表征的模型配置、歌词表征说明）；
/// * 底部：统一任务列表（任务名、状态、进度条、其他信息如来源插件、单条 开启/暂停/重试/删除、失败跳转统一日志）。
library;

import 'package:flutter/material.dart';

import '../../ui-base/theme/design_tokens.dart';
import '../../ui-base/layout/sub_header.dart';
import '../../ui-base/ui_kit.dart';

enum ProcessTaskStatus { pending, running, paused, done, failed }

String processStatusLabel(ProcessTaskStatus s) => switch (s) {
      ProcessTaskStatus.pending => '等待',
      ProcessTaskStatus.running => '处理中',
      ProcessTaskStatus.paused => '已暂停',
      ProcessTaskStatus.done => '完成',
      ProcessTaskStatus.failed => '失败',
    };

class ProcessTaskItem {
  const ProcessTaskItem({
    required this.title,
    required this.status,
    required this.progress,
    this.meta,
    this.steps = const [],
    this.currentStep,
    this.onStart,
    this.onPause,
    this.onRetry,
    this.onDelete,
  });

  final String title;
  final ProcessTaskStatus status;

  /// 0.0 .. 1.0
  final double progress;

  /// 其他信息（例如：提取来自的插件 / 艺人 / 阶段说明）。
  final String? meta;

  /// 流程分段名称（非空时展示分段进度条）。
  final List<String> steps;

  /// 当前正在执行的步骤名（用于运行态提示）。
  final String? currentStep;

  final VoidCallback? onStart;
  final VoidCallback? onPause;
  final VoidCallback? onRetry;
  final VoidCallback? onDelete;
}

class ProcessDetailView extends StatelessWidget {
  const ProcessDetailView({
    required this.title,
    required this.subtitle,
    required this.doneCount,
    required this.failedCount,
    required this.waitCount,
    required this.overallFraction,
    required this.tasks,
    this.currentTask,
    this.extraSection = const [],
    this.emptyText = '当前没有处理任务',
    this.onBatchStart,
    this.onBatchPause,
    this.onBatchRetry,
    this.onBatchDelete,
    super.key,
  });

  final String title;
  final String subtitle;
  final int doneCount;
  final int failedCount;
  final int waitCount;
  final double overallFraction;
  final String? currentTask;
  final List<Widget> extraSection;
  final List<ProcessTaskItem> tasks;
  final String emptyText;

  final VoidCallback? onBatchStart;
  final VoidCallback? onBatchPause;
  final VoidCallback? onBatchRetry;
  final VoidCallback? onBatchDelete;

  @override
  Widget build(BuildContext context) {
    final edge = edgeInsets(context);
    final p = Theme.of(context).extension<IaPalette>()!;
    final idle = currentTask == null || currentTask!.isEmpty;

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(edge.left, IaSpacing.l, edge.right, 40),
          children: [
            SubHeader(title: title),
            const SizedBox(height: IaSpacing.xs),
            Text(subtitle,
                style: TextStyle(fontSize: 13.5, color: context.ia.textLow)),
            const SizedBox(height: IaSpacing.l),

            // ── 顶部：当前处理情况 ──
            Container(
              padding: const EdgeInsets.all(IaSpacing.m),
              decoration: BoxDecoration(
                color: context.ia.raise,
                border: Border.all(color: context.ia.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('当前处理情况',
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: IaType.semibold,
                          color: context.ia.textMid)),
                  const SizedBox(height: IaSpacing.s),
                  Wrap(
                    spacing: IaSpacing.xl,
                    runSpacing: IaSpacing.xs,
                    children: [
                      _stat(context, '成功', doneCount, p.accent),
                      _stat(context, '失败', failedCount,
                          failedCount > 0 ? context.ia.error : context.ia.textMid),
                      _stat(context, '等待', waitCount, context.ia.textMid),
                    ],
                  ),
                  const SizedBox(height: IaSpacing.s),
                  Text(
                    idle ? '当前处理：空闲' : '当前处理：$currentTask',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13.5,
                        color: idle ? context.ia.textLow : context.ia.textHi),
                  ),
                  const SizedBox(height: IaSpacing.s),
                  _ProgressBar(
                    fraction: overallFraction.clamp(0.0, 1.0),
                    color: p.accent,
                    height: 4,
                  ),
                  const SizedBox(height: IaSpacing.m),
                  // ── 批量操作栏 ──
                  Wrap(
                    spacing: IaSpacing.l,
                    runSpacing: IaSpacing.s,
                    children: [
                      _batchBtn(context, '全部开始', onBatchStart, p.accent),
                      _batchBtn(context, '全部暂停', onBatchPause, p.accent),
                      _batchBtn(context, '全部重试', onBatchRetry, p.accent),
                      _batchBtn(context, '全部删除', onBatchDelete, context.ia.error),
                    ],
                  ),
                ],
              ),
            ),

            if (extraSection.isNotEmpty) ...[
              const SizedBox(height: IaSpacing.l),
              ...extraSection,
            ],

            const SizedBox(height: IaSpacing.xl),
            Text('处理任务（${tasks.length}）',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: IaType.semibold,
                    color: context.ia.textMid)),
            const SizedBox(height: IaSpacing.s),

            if (tasks.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: IaSpacing.m),
                child: Text(emptyText,
                    style: TextStyle(fontSize: 14, color: context.ia.textLow)),
              ),

            for (final t in tasks) ...[
              _TaskRow(item: t),
              const SizedBox(height: IaSpacing.s),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stat(BuildContext context, String label, int count, Color color) =>
      Text.rich(
        TextSpan(children: [
          TextSpan(
              text: '$count',
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: IaType.light,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          TextSpan(
              text: ' $label',
              style: TextStyle(fontSize: 12, color: context.ia.textLow)),
        ]),
      );

  Widget _batchBtn(
      BuildContext context, String label, VoidCallback? onTap, Color color) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: IaType.semibold,
          color: enabled ? color : context.ia.textLow.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.item});

  final ProcessTaskItem item;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<IaPalette>()!;
    final failed = item.status == ProcessTaskStatus.failed;
    final done = item.status == ProcessTaskStatus.done;
    final statusColor = failed
        ? context.ia.error
        : done
            ? p.accent
            : context.ia.textLow;
    final pct = done ? 100 : (item.progress * 100).round().clamp(0, 100);

    return Container(
      padding: const EdgeInsets.all(IaSpacing.m),
      decoration: BoxDecoration(
        border: Border.all(color: context.ia.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: IaType.list,
                        color: failed ? context.ia.error : context.ia.textHi)),
              ),
              const SizedBox(width: IaSpacing.s),
              Text('${processStatusLabel(item.status)} · $pct%',
                  style: TextStyle(fontSize: 13, color: statusColor)),
            ],
          ),
          if (item.meta != null && item.meta!.isNotEmpty) ...[
            const SizedBox(height: IaSpacing.xs),
            Text(item.meta!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: context.ia.textLow)),
          ],
          const SizedBox(height: IaSpacing.s),
          _ProgressBar(
            fraction: done ? 1.0 : item.progress.clamp(0.0, 1.0),
            color: failed ? context.ia.error : p.accent,
          ),
          const SizedBox(height: IaSpacing.s),
          Wrap(
            spacing: IaSpacing.l,
            runSpacing: IaSpacing.xs,
            children: [
              if (item.onStart != null) _action('开启', item.onStart!, p.accent),
              if (item.onPause != null) _action('暂停', item.onPause!, p.accent),
              if (item.onRetry != null) _action('重试', item.onRetry!, p.accent),
              if (item.onDelete != null)
                _action('删除', item.onDelete!, context.ia.error),
            ],
          ),
        ],
      ),
    );
  }

  Widget _action(String label, VoidCallback onTap, Color color) =>
      GestureDetector(
        onTap: onTap,
        child: Text(label, style: TextStyle(fontSize: 13, color: color)),
      );
}

/// 连续进度条：底层仍由分段步骤驱动真实进度，UI 仅呈现完整单条。
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({
    required this.fraction,
    required this.color,
    this.height = 3.5,
  });

  final double fraction;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final track = context.ia.hairlineStrong;
    return LayoutBuilder(
      builder: (context, box) {
        final f = fraction.clamp(0.0, 1.0);
        return Container(
          width: box.maxWidth,
          height: height,
          color: track,
          alignment: Alignment.centerLeft,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            width: box.maxWidth * f,
            height: height,
            color: color,
          ),
        );
      },
    );
  }
}
