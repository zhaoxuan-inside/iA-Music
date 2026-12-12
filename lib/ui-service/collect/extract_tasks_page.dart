/// 提取任务详情：使用统一 [ProcessDetailView] 展示顶部总览、批量操作与逐条任务流
/// （任务名、来源插件、状态、进度条、开启/暂停/重试/删除、失败跳转统一日志）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/ui_kit.dart';
import '../shared/process_detail_view.dart';
import 'collect_state.dart';

ProcessTaskStatus _mapStatus(CollectStatusCol status) => switch (status) {
      CollectStatusCol.pending || CollectStatusCol.blocked =>
        ProcessTaskStatus.pending,
      CollectStatusCol.running => ProcessTaskStatus.running,
      CollectStatusCol.done => ProcessTaskStatus.done,
      CollectStatusCol.failed => ProcessTaskStatus.failed,
      CollectStatusCol.paused => ProcessTaskStatus.paused,
    };

class ExtractTasksPage extends ConsumerWidget {
  const ExtractTasksPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tasks = ref.watch(collectTasksProvider).value ?? const [];
    final api = ref.read(collectTasksApiProvider);
    final done = tasks.where((t) => t.status == CollectStatusCol.done).length;
    final failed =
        tasks.where((t) => t.status == CollectStatusCol.failed).length;
    final wait = tasks.length - done - failed;
    final runningTask = [
      for (final t in tasks)
        if (t.status == CollectStatusCol.running)
          (t.title.isEmpty ? t.url : t.title),
    ].firstOrNull;
    final hasPausedOrPending = tasks.any((t) =>
        t.status == CollectStatusCol.paused ||
        t.status == CollectStatusCol.pending);
    final hasRunningOrPending = tasks.any((t) =>
        t.status == CollectStatusCol.running ||
        t.status == CollectStatusCol.pending);

    final sortedTasks = [...tasks]..sort((a, b) {
        int rank(CollectStatusCol s) => switch (s) {
              CollectStatusCol.running => 0,
              CollectStatusCol.failed => 1,
              CollectStatusCol.pending || CollectStatusCol.blocked => 2,
              CollectStatusCol.paused => 3,
              CollectStatusCol.done => 4,
            };
        return rank(a.status).compareTo(rank(b.status));
      });

    return ProcessDetailView(
      title: '下载详情',
      subtitle: '${tasks.length} 项任务 · 完成后自动添加到曲库',
      doneCount: done,
      failedCount: failed,
      waitCount: wait,
      overallFraction: tasks.isEmpty ? 0.0 : done / tasks.length,
      currentTask: runningTask,
      emptyText: '当前没有下载任务',
      onBatchStart: hasPausedOrPending ? () => unawaited(api.startAll()) : null,
      onBatchPause:
          hasRunningOrPending ? () => unawaited(api.pauseAll()) : null,
      onBatchRetry: failed > 0
          ? () async {
              final n = await api.retryFailed();
              unawaited(api.drive());
              if (context.mounted) {
                showWpToast(context, title: '下载', message: '已重试 $n 个失败任务');
              }
            }
          : null,
      onBatchDelete: tasks.isNotEmpty
          ? () async {
              await api.deleteAll();
              if (context.mounted) {
                showWpToast(context, title: '下载', message: '已清空全部任务');
              }
            }
          : null,
      tasks: [
        for (final t in sortedTasks)
          ProcessTaskItem(
            title: t.title.isEmpty ? t.url : t.title,
            status: _mapStatus(t.status),
            progress: t.progress / 100,
            steps: const [],
            currentStep: null,
            meta: '来自：${t.source}',
            onStart: t.status == CollectStatusCol.paused
                ? () => unawaited(api.startTask(t.id))
                : null,
            onPause: (t.status == CollectStatusCol.pending ||
                    t.status == CollectStatusCol.running)
                ? () => unawaited(api.pauseTask(t.id))
                : null,
            onRetry: t.status == CollectStatusCol.failed
                ? () => unawaited(api.startTask(t.id))
                : null,
            onDelete: () => unawaited(api.deleteTask(t.id)),
          ),
      ],
    );
  }
}
