/// 处理阶段详情页：使用统一 [ProcessDetailView] 展示顶部总览、批量操作与逐曲任务流
/// （任务名、阶段来源、状态、进度条、开启/暂停/重试/删除、失败跳转统一日志）。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../abstract/models/track.dart';
import '../../app/config/asr_config.dart';
import '../../app/config/embedding_config.dart';
import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../../ui-base/ui_kit.dart';
import '../library/library_state.dart';
import '../shared/asr_model_sheet.dart';
import '../shared/embedding_model_sheet.dart';
import '../shared/process_detail_view.dart';
import 'enrich_state.dart';
import 'process_failures.dart';

/// 阶段 UI 展示名：将内部表征术语映射为面向用户的白话名称。
String stageDisplayName(String stage) => switch (stage) {
      '提取' => '下载',
      '音轨' => '曲目序号',
      '歌曲表征' => '听感分析',
      '歌词表征' => '歌词分析',
      _ => stage,
    };

class StageDetailPage extends ConsumerWidget {
  const StageDetailPage({required this.stage, super.key});

  /// 阶段标签（与 DAO watchEnrichStages 口径一致）。
  final String stage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stages = ref.watch(enrichStagesProvider).value ?? const <EnrichStage>[];
    final row = stages.where((s) => s.label == stage).firstOrNull ??
        EnrichStage(stage, 0, 0, 0);
    final enrich = ref.watch(enrichProvider);
    final current = enrich.stageCurrent[stage];
    final tracks =
        ref.watch(tracksProvider(TrackSort.title)).value ?? const <Track>[];
    final doneIds = switch (stage) {
      '歌曲表征' => ref.watch(vectorTrackIdsProvider('audio')).value ?? const <int>{},
      '歌词表征' => ref.watch(vectorTrackIdsProvider('lyrics')).value ?? const <int>{},
      '歌词' => ref.watch(lyricsTrackIdsProvider).value ?? const <int>{},
      _ => const <int>{},
    };
    final step = enrich.stageSteps[stage];
    final failedTitles = {
      for (final f in ref.watch(processFailuresProvider))
        if (f.kind.contains(stage)) f.title,
    };
    final wait = math.max(0, row.total - row.done - row.failed);
    final frac = row.total <= 0 ? 0.0 : (row.done / row.total).clamp(0.0, 1.0);
    final ctrl = ref.read(enrichProvider.notifier);

    final items = [
      for (final t in tracks)
        _trackTaskItem(
            context, ref, t, enrich, current, step, doneIds, failedTitles),
    ]..sort((a, b) {
        int rank(ProcessTaskStatus s) => switch (s) {
              ProcessTaskStatus.running => 0,
              ProcessTaskStatus.failed => 1,
              ProcessTaskStatus.pending => 2,
              ProcessTaskStatus.paused => 3,
              ProcessTaskStatus.done => 4,
            };
        return rank(a.status).compareTo(rank(b.status));
      });

    return ProcessDetailView(
      title: stageDisplayName(stage),
      subtitle: '',
      doneCount: row.done,
      failedCount: row.failed,
      waitCount: wait,
      overallFraction: frac,
      currentTask: current,
      extraSection: [
        if (stage == '歌词') ..._asrModelSection(context, ref),
        if (stage == '歌曲表征') ..._modelSection(context, ref),
      ],
      onBatchStart: !enrich.running
          ? () => unawaited(ctrl.runOnce())
          : null,
      onBatchPause: enrich.running ? ctrl.pause : null,
      onBatchRetry: () => unawaited(ctrl.runOnce(reset: true)),
      onBatchDelete: () => unawaited(_clearStage(context, ref)),
      tasks: items,
    );
  }

  ProcessTaskItem _trackTaskItem(
    BuildContext context,
    WidgetRef ref,
    Track t,
    EnrichState enrich,
    String? current,
    ({String title, double progress, String stepLabel})? step,
    Set<int> doneIds,
    Set<String> failedTitles,
  ) {
    final ctrl = ref.read(enrichProvider.notifier);
    final isCurrent = current != null && current == t.title && enrich.running;
    final status = isCurrent
        ? ProcessTaskStatus.running
        : enrich.paused
            ? ProcessTaskStatus.paused
            : _inferTrackStatus(t, doneIds, failedTitles);
    final liveStep = isCurrent && step != null && step.title == t.title
        ? step
        : null;
    final progress = status == ProcessTaskStatus.done
        ? 1.0
        : (liveStep?.progress ?? (isCurrent ? 0.15 : 0.0));
    return ProcessTaskItem(
      title: t.title,
      status: status,
      progress: progress,
      steps: const [],
      currentStep: null,
      meta: '${t.artistDisplay} · ${stageDisplayName(stage)}',
      onStart: !enrich.running && status != ProcessTaskStatus.done
          ? () => unawaited(ctrl.runOnce())
          : null,
      onPause: enrich.running ? ctrl.pause : null,
      onRetry: status == ProcessTaskStatus.failed
          ? () => unawaited(ctrl.runOnce(reset: true))
          : null,
      onDelete: () => unawaited(_clearTrack(context, ref, t)),
    );
  }

  ProcessTaskStatus _inferTrackStatus(
      Track t, Set<int> doneIds, Set<String> failedTitles) {
    final done = switch (stage) {
      '封面' => t.coverPath != null && t.coverPath!.isNotEmpty,
      '歌手' => t.artist.isNotEmpty,
      '专辑' => t.album.isNotEmpty,
      '音轨' => t.trackNo > 0,
      '歌词' || '歌曲表征' || '歌词表征' => doneIds.contains(t.id),
      _ => !t.needsMeta,
    };
    if (done) return ProcessTaskStatus.done;
    return failedTitles.contains(t.title)
        ? ProcessTaskStatus.failed
        : ProcessTaskStatus.pending;
  }

  Future<void> _clearStage(BuildContext context, WidgetRef ref) async {
    if (stage == '歌词表征' || stage == '歌曲表征') {
      final kind = stage == '歌词表征' ? 'lyrics' : 'audio';
      final model = kind == 'audio'
          ? await ref.read(activeModelIdProvider.future)
          : null;
      final n = await ref
          .read(vectorRepoProvider)
          .clearVectors(kind: kind, model: model);
      if (context.mounted) {
        showWpToast(context, title: stageDisplayName(stage), message: '已清空 $n 条分析记录');
      }
      return;
    }
    await ref.read(libraryRepoProvider).resetForRetry();
    if (context.mounted) {
      showWpToast(context, title: stageDisplayName(stage), message: '已重置本阶段待处理状态');
    }
  }

  Future<void> _clearTrack(BuildContext context, WidgetRef ref, Track t) async {
    if (stage == '歌词表征' || stage == '歌曲表征') {
      final kind = stage == '歌词表征' ? 'lyrics' : 'audio';
      final model = kind == 'audio'
          ? await ref.read(activeModelIdProvider.future)
          : null;
      await ref
          .read(vectorRepoProvider)
          .clearVectors(kind: kind, model: model);
    } else {
      await ref.read(libraryRepoProvider).resetForRetry();
    }
    if (context.mounted) {
      showWpToast(context, title: stageDisplayName(stage), message: '已重置「${t.title}」任务状态');
    }
  }

  List<Widget> _asrModelSection(BuildContext context, WidgetRef ref) {
    final activeId =
        ref.watch(activeAsrModelIdProvider).value ?? kAsrDefaultModel;
    return [
      Text('语音识别模型',
          style: TextStyle(
              fontSize: 13,
              fontWeight: IaType.semibold,
              color: context.ia.textMid)),
      const SizedBox(height: IaSpacing.s),
      InkWell(
        onTap: () => showAsrModelSheet(context, ref),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: IaSpacing.m, vertical: IaSpacing.l),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.ia.hairline))),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('当前模型',
                      style: TextStyle(
                          fontSize: IaType.list, color: context.ia.textHi)),
                  const SizedBox(height: IaSpacing.xs),
                  Text(
                      activeId == kAsrDefaultModel
                          ? '内置默认模型'
                          : '自定义模型',
                      style: TextStyle(
                          fontSize: 12.5, color: context.ia.textLow)),
                ],
              ),
            ),
            Text('更换',
                style: TextStyle(
                    fontSize: 13.5,
                    color: Theme.of(context).extension<IaPalette>()!.accent)),
          ]),
        ),
      ),
    ];
  }

  /// 歌曲表征 · 模型配置段（换模型/恢复内置 → 共享面板）。
  List<Widget> _modelSection(BuildContext context, WidgetRef ref) {
    final activeId =
        ref.watch(activeModelIdProvider).value ?? kEmbeddingModel;
    return [
      Text('分析模型',
          style: TextStyle(
              fontSize: 13,
              fontWeight: IaType.semibold,
              color: context.ia.textMid)),
      const SizedBox(height: IaSpacing.s),
      InkWell(
        onTap: () => showEmbeddingModelSheet(context, ref),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: IaSpacing.m, vertical: IaSpacing.l),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.ia.hairline))),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('当前模型',
                      style: TextStyle(
                          fontSize: IaType.list, color: context.ia.textHi)),
                  const SizedBox(height: IaSpacing.xs),
                  Text(
                      activeId == kEmbeddingModel
                          ? '内置默认模型'
                          : '自定义模型',
                      style: TextStyle(
                          fontSize: 12.5, color: context.ia.textLow)),
                ],
              ),
            ),
            Text('更换',
                style: TextStyle(
                    fontSize: 13.5,
                    color: Theme.of(context).extension<IaPalette>()!.accent)),
          ]),
        ),
      ),
    ];
  }
}
