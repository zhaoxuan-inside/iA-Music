/// 补全域 UI 状态：只做 EnrichmentScheduler 进度投影与指令转发（不含调度逻辑）。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../abstract/models/track.dart';
import '../../app/config/embedding_config.dart';
import '../../app/providers.dart';
import '../../service/enrich/enrichment_scheduler.dart';
import '../shared/diagnostics_state.dart';
import 'process_failures.dart';

typedef EnrichState = EnrichProgress;

final enrichmentSchedulerProvider = Provider<EnrichmentScheduler>((ref) {
  late final EnrichmentScheduler scheduler;
  scheduler = EnrichmentScheduler(
    library: ref.watch(libraryRepoProvider),
    vectors: ref.watch(vectorRepoProvider),
    getService: () => ref.read(enrichmentServiceProvider.future),
    getActiveModelId: () => ref.read(activeModelIdProvider.future),
    onState: (next) {
      ref.read(enrichProvider.notifier)._sync(next);
    },
    onDiagnostic: (source, error, [st]) =>
        unawaited(ref.read(diagnosticsProvider.notifier).record(source, error, st)),
    onStageFailure: (stage, title, error) =>
        unawaited(ref.read(enrichFailuresProvider.notifier).record(stage, title, error)),
  );
  return scheduler;
});

class EnrichController extends Notifier<EnrichState> {
  @override
  EnrichState build() {
    ref.keepAlive();
    return const EnrichState();
  }

  void _sync(EnrichState next) {
    state = next;
  }

  EnrichmentScheduler get _scheduler => ref.read(enrichmentSchedulerProvider);

  Future<void> resumeIfNeeded() => _scheduler.resumeIfNeeded();

  Future<void> runOnce({bool reset = false}) =>
      _scheduler.runOnce(reset: reset);

  void pause() => _scheduler.pause();
}

final enrichProvider =
    NotifierProvider<EnrichController, EnrichState>(EnrichController.new);

/// 补全阶段进度（歌名/歌词/封面/歌手/表征）。
final enrichStagesProvider = StreamProvider<List<EnrichStage>>((ref) async* {
  final mid = await ref.watch(activeModelIdProvider.future);
  yield* ref.watch(libraryRepoProvider).watchEnrichStages(embeddingModel: mid);
});

/// 实时已落库向量的 trackId 集合（kind = 'audio' | 'lyrics'）。
final vectorTrackIdsProvider =
    StreamProvider.family<Set<int>, String>((ref, kind) async* {
  final model = kind == 'audio'
      ? await ref.watch(activeModelIdProvider.future)
      : kLyricVectorModel;
  yield* ref.watch(vectorRepoProvider).watchVectorTrackIds(model, kind: kind);
});

/// 实时已有有效歌词的 trackId 集合（与 watchEnrichStages 口径一致）。
final lyricsTrackIdsProvider = StreamProvider<Set<int>>(
    (ref) => ref.watch(libraryRepoProvider).watchTrackIdsWithLyrics());
