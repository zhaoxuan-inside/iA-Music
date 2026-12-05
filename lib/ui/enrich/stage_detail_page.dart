/// 处理阶段详情页：使用统一 [ProcessDetailView] 展示顶部总览、批量操作与逐曲任务流
/// （任务名、阶段来源、状态、进度条、开启/暂停/重试/删除、失败跳转统一日志）。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/embedding_config.dart';
import '../../app/providers.dart';
import '../../app/theme/design_tokens.dart';
import '../../domain/entities/track.dart';
import '../../state/enrich_controller.dart';
import '../../state/library_providers.dart';
import '../../state/process_failures.dart';
import '../components/mapped/embedding_model_sheet.dart';
import '../shared/ui_kit.dart';
import 'process_detail_view.dart';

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
    final failedTitles = {
      for (final f in ref.watch(processFailuresProvider))
        if (f.kind.contains(stage)) f.title,
    };
    final wait = math.max(0, row.total - row.done - row.failed);
    final frac = row.total <= 0 ? 0.0 : (row.done / row.total).clamp(0.0, 1.0);
    final ctrl = ref.read(enrichProvider.notifier);

    return ProcessDetailView(
      title: stage,
      subtitle: '后台补全阶段 · 全部失败日志收口于系统日志',
      doneCount: row.done,
      failedCount: row.failed,
      waitCount: wait,
      overallFraction: frac,
      currentTask: current,
      extraSection: [
        if (stage == '歌曲表征') ..._modelSection(context, ref),
        if (stage == '歌词表征')
          const Text(
              '词域哈希嵌入 lyr-hashing-256-v1 · 宿主 Dart 纯计算（无模型无网络），'
              '喂歌词相似电台。删除向量后重跑补全即重算。',
              style: TextStyle(
                  fontSize: 12.5, height: 1.6, color: Color(0xFF6A6A6A))),
      ],
      onBatchStart: !enrich.running
          ? () => unawaited(ctrl.runOnce())
          : null,
      onBatchPause: enrich.running ? ctrl.pause : null,
      onBatchRetry: () => unawaited(ctrl.runOnce(reset: true)),
      onBatchDelete: () => unawaited(_clearStage(context, ref)),
      tasks: [
        for (final t in tracks)
          _trackTaskItem(context, ref, t, enrich, current, failedTitles),
      ],
    );
  }

  ProcessTaskItem _trackTaskItem(
    BuildContext context,
    WidgetRef ref,
    Track t,
    EnrichState enrich,
    String? current,
    Set<String> failedTitles,
  ) {
    final ctrl = ref.read(enrichProvider.notifier);
    final isCurrent = current != null && current == t.title && enrich.running;
    final status = isCurrent
        ? ProcessTaskStatus.running
        : enrich.paused
            ? ProcessTaskStatus.paused
            : _inferTrackStatus(t, failedTitles);
    return ProcessTaskItem(
      title: t.title,
      status: status,
      progress: status == ProcessTaskStatus.done ? 1.0 : 0.0,
      meta: '${t.artistDisplay} · $stage',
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

  ProcessTaskStatus _inferTrackStatus(Track t, Set<String> failedTitles) {
    final done = switch (stage) {
      '封面' => t.coverPath != null && t.coverPath!.isNotEmpty,
      '歌手' => t.artist.isNotEmpty,
      '专辑' => t.album.isNotEmpty,
      '音轨' => t.trackNo > 0,
      _ => !t.needsMeta,
    };
    if (done) return ProcessTaskStatus.done;
    return failedTitles.contains(t.title)
        ? ProcessTaskStatus.failed
        : ProcessTaskStatus.pending;
  }

  Future<void> _clearStage(BuildContext context, WidgetRef ref) async {
    final db = ref.read(dbProvider);
    if (stage == '歌词表征' || stage == '歌曲表征') {
      final kind = stage == '歌词表征' ? 'lyrics' : 'audio';
      final model = kind == 'audio'
          ? await ref.read(activeModelIdProvider.future)
          : null;
      final n = await db.vectorDao.clearVectors(kind: kind, model: model);
      if (context.mounted) {
        showWpToast(context, title: stage, message: '已清空 $n 条向量');
      }
      return;
    }
    await db.libraryDao.resetForRetry();
    if (context.mounted) {
      showWpToast(context, title: stage, message: '已重置本阶段待处理状态');
    }
  }

  Future<void> _clearTrack(BuildContext context, WidgetRef ref, Track t) async {
    if (stage == '歌词表征' || stage == '歌曲表征') {
      final kind = stage == '歌词表征' ? 'lyrics' : 'audio';
      final model = kind == 'audio'
          ? await ref.read(activeModelIdProvider.future)
          : null;
      await ref
          .read(dbProvider)
          .vectorDao
          .clearVectors(kind: kind, model: model);
    } else {
      await ref.read(dbProvider).libraryDao.resetForRetry();
    }
    if (context.mounted) {
      showWpToast(context, title: stage, message: '已重置「${t.title}」任务状态');
    }
  }

  /// 歌曲表征 · 模型配置段（换模型/恢复内置 → 共享面板）。
  List<Widget> _modelSection(BuildContext context, WidgetRef ref) {
    final activeId =
        ref.watch(activeModelIdProvider).value ?? kEmbeddingModel;
    return [
      Text('模型配置',
          style: TextStyle(
              fontSize: 13,
              fontWeight: IaType.semibold,
              color: IaColors.textMid)),
      const SizedBox(height: IaSpacing.s),
      InkWell(
        onTap: () => showEmbeddingModelSheet(context, ref),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: IaSpacing.m, vertical: IaSpacing.l),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: IaColors.hairline))),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('推理模型',
                      style: TextStyle(
                          fontSize: IaType.list, color: IaColors.textHi)),
                  const SizedBox(height: IaSpacing.xs),
                  Text(
                      activeId == kEmbeddingModel
                          ? '内置 YAMNet · $kEmbeddingModel'
                          : '自定义 · $activeId',
                      style: TextStyle(
                          fontSize: 12.5, color: IaColors.textLow)),
                ],
              ),
            ),
            Text('更换 ›',
                style: TextStyle(
                    fontSize: 13.5,
                    color: Theme.of(context).extension<IaPalette>()!.accent)),
          ]),
        ),
      ),
    ];
  }
}
