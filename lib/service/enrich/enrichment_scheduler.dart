/// 多阶段补全调度器（service 层：纯 Dart，不依赖 Riverpod/UI 生命周期）。
///
/// 负责元数据、封面、声学向量、词域向量的交错批处理调度与池账核算；
/// UI 层的 EnrichController 只订阅进度快照并转发指令。
library;

import 'dart:math' as math;

import '../../abstract/repository/library_repository.dart';
import '../../abstract/repository/vector_repository.dart';
import 'enrichment_service.dart';

class EnrichProgress {
  const EnrichProgress({
    this.running = false,
    this.paused = false,
    this.done = 0,
    this.total = 0,
    this.currentTitle = '',
    this.stageCurrent = const {},
    this.lastSummary = '',
  });

  final bool running;
  final bool paused;
  final int done;
  final int total;
  final String currentTitle;
  final Map<String, String> stageCurrent;
  final String lastSummary;

  EnrichProgress copyWith({
    bool? running,
    bool? paused,
    int? done,
    int? total,
    String? currentTitle,
    Map<String, String>? stageCurrent,
    String? lastSummary,
  }) =>
      EnrichProgress(
        running: running ?? this.running,
        paused: paused ?? this.paused,
        done: done ?? this.done,
        total: total ?? this.total,
        currentTitle: currentTitle ?? this.currentTitle,
        stageCurrent: stageCurrent ?? this.stageCurrent,
        lastSummary: lastSummary ?? this.lastSummary,
      );
}

class EnrichmentScheduler {
  EnrichmentScheduler({
    required LibraryRepository library,
    required VectorRepository vectors,
    required Future<EnrichmentService> Function() getService,
    required Future<String> Function() getActiveModelId,
    required void Function(EnrichProgress state) onState,
    this.onDiagnostic,
    this.onStageFailure,
  })  : _library = library,
        _vectors = vectors,
        _getService = getService,
        _getActiveModelId = getActiveModelId,
        _onState = onState;

  final LibraryRepository _library;
  final VectorRepository _vectors;
  final Future<EnrichmentService> Function() _getService;
  final Future<String> Function() _getActiveModelId;
  final void Function(EnrichProgress state) _onState;
  final void Function(String source, Object error, [StackTrace? st])?
      onDiagnostic;
  final void Function(String stage, String title, Object error)? onStageFailure;

  static const List<String> _metaStages = ['歌名', '歌词', '歌手', '专辑', '音轨'];

  EnrichProgress _state = const EnrichProgress();
  bool _paused = false;

  EnrichProgress get state => _state;

  void _emit(EnrichProgress next) {
    _state = next;
    _onState(next);
  }

  void pause() {
    _paused = true;
    _emit(_state.copyWith(paused: true));
  }

  /// 启动续跑 / 扫描与收集入库后的按需补全：运行中或两池皆空一律 no-op。
  Future<void> resumeIfNeeded() async {
    if (_state.running) {
      return;
    }
    if (await _library.countNeedsEnrichment() > 0) {
      await runOnce();
      return;
    }
    if (await _library.countWithoutCover() > 0) {
      await runOnce();
      return;
    }
    final svc = await _getService();
    if (svc.embeddingPort == null) {
      return;
    }
    final mid = await _getActiveModelId();
    if (await _vectors.countWithoutVector(model: mid) == 0) {
      return;
    }
    await runOnce();
  }

  /// 跑一轮交错补全（元数据 → 封面 → 声学向量 → 词域向量）。
  Future<void> runOnce({bool reset = false}) async {
    if (_state.running) {
      return;
    }
    _paused = false;
    _emit(const EnrichProgress(running: true));
    try {
      final svc = await _getService();
      if (reset) {
        await _library.resetForRetry();
      }

      final midTotal = await _library.countNeedsEnrichment();
      _emit(_state.copyWith(total: midTotal));
      final cTotal = await _library.countWithoutCover();
      final hasPort = svc.embeddingPort != null;
      final mid = await _getActiveModelId();
      final vTotal =
          hasPort ? await _vectors.countWithoutVector(model: mid) : 0;

      var adopted = 0;
      var covered = 0;
      var embedded = 0;
      var lyricEmbedded = 0;
      var metaActive = midTotal > 0;
      var coverActive = svc.coverChain != null && cTotal > 0;
      var vectorActive = hasPort && vTotal > 0;
      var modelReady = !hasPort;
      final stalls = <String>[];

      var metaDone = 0;
      var metaRemain = midTotal;
      var vRemain = vTotal;

      final lyricTotal = await _vectors.countWithoutLyricVector();
      var lyricRemain = lyricTotal;
      var lyricActive = lyricTotal > 0;

      for (var round = 0;
          !_paused &&
              round < 200 &&
              (metaActive || coverActive || vectorActive || lyricActive);
          round++) {
        if (metaActive) {
          final remainBefore = await _library.countNeedsEnrichment();
          _emit(_state.copyWith(total: metaDone + remainBefore));
          final (ok, processed) = await svc.enrichPending(
            limit: 20,
            onProgress: (title, batchDone, _) => _emit(_state.copyWith(
              currentTitle: title,
              done: metaDone + batchDone,
              stageCurrent: {
                ..._state.stageCurrent,
                '歌名': title,
                '歌词': title,
                '歌手': title,
                '专辑': title,
                '音轨': title,
              },
            )),
            onError: (title, e, stages) {
              onDiagnostic?.call('补全 · $title', e);
              onStageFailure?.call(stages.join('·'), title, e);
            },
            onSoftError: (source, e) => onDiagnostic?.call(source, e),
          );
          adopted += ok;
          metaDone += processed;
          final remain = await _library.countNeedsEnrichment();
          metaRemain = remain;
          _emit(_state.copyWith(
            done: metaDone,
            total: math.max(metaDone + remain, _state.total),
            stageCurrent: _without(_state.stageCurrent,
                remain == 0 ? _metaStages : const <String>[]),
          ));
          if (processed == 0) {
            metaActive = false;
            _emit(_state.copyWith(
                stageCurrent: _without(_state.stageCurrent, _metaStages)));
            stalls.add(
                '元数据中断：连续失败（网络不可用或文件不可读？）池内仍剩 $remain 首待补全');
          } else if (remain == 0) {
            metaActive = false;
          }
        }

        if (coverActive) {
          final before = await _library.countWithoutCover();
          final (cOk, cProcessed) = await svc.coverPending(
            limit: 20,
            onProgress: (title, _, _) => _emit(_state.copyWith(
              currentTitle: title,
              stageCurrent: {..._state.stageCurrent, '封面': title},
            )),
          );
          covered += cOk;
          final after = await _library.countWithoutCover();
          if (cProcessed == 0 || after >= before || after == 0) {
            coverActive = false;
            _emit(_state.copyWith(
                stageCurrent: _without(_state.stageCurrent, const ['封面'])));
          }
        }

        if (vectorActive) {
          if (!modelReady) {
            final modelPath = await svc.resolveModelOnce();
            if (modelPath == null) {
              vectorActive = false;
              stalls.add('向量中断：嵌入模型不可用（下载失败或源不可达？）');
              onDiagnostic?.call(
                  '向量中断', StateError('嵌入模型不可用（下载失败或源不可达）'));
              continue;
            }
            modelReady = true;
          }
          final before = await _vectors.countWithoutVector(model: mid);
          final (vOk, vProcessed) = await svc.embedPending(
            limit: 20,
            modelId: mid,
            onProgress: (title, _, _) => _emit(_state.copyWith(
              currentTitle: title,
              stageCurrent: {..._state.stageCurrent, '歌曲表征': title},
            )),
            onError: (title, e, stages) {
              onDiagnostic?.call('补全向量 · $title', e);
              onStageFailure?.call(stages.join('·'), title, e);
            },
            onSoftError: (source, e) => onDiagnostic?.call(source, e),
          );
          embedded += vOk;
          final after = await _vectors.countWithoutVector(model: mid);
          vRemain = after;
          if (vProcessed == 0 || after >= before || after == 0) {
            vectorActive = false;
            _emit(_state.copyWith(
                stageCurrent: _without(_state.stageCurrent, const ['歌曲表征'])));
            if (vProcessed == 0 && before > 0) {
              vRemain = after;
              stalls.add(
                  '向量中断：嵌入端口不可用或连续失败，池内仍剩 $after 首未算');
            }
          }
        }

        if (lyricActive) {
          final before = await _vectors.countWithoutLyricVector();
          final (lOk, lProcessed) = await svc.lyricVectorPending(
            limit: 20,
            onProgress: (title, _, _) => _emit(_state.copyWith(
              currentTitle: title,
              stageCurrent: {..._state.stageCurrent, '歌词表征': title},
            )),
            onSoftError: (source, e) => onDiagnostic?.call(source, e),
          );
          lyricEmbedded += lOk;
          final after = await _vectors.countWithoutLyricVector();
          lyricRemain = after;
          if (lProcessed == 0 || after >= before || after == 0) {
            lyricActive = false;
            _emit(_state.copyWith(
                stageCurrent: _without(_state.stageCurrent, const ['歌词表征'])));
            if (lProcessed == 0 && before > 0) {
              stalls.add('词向量中断：连续失败（歌词文件缺失或不可读？）池内仍剩 $after 首未算');
            }
          }
        }
      }

      if (hasPort) {
        final vGap = await _vectors.countAliveWithoutVector(model: mid);
        if (vGap > 0) {
          stalls.add(
              '向量中断：还差 $vGap 首未算——全部连续失败暂出池，「重试全部失败项」可翻案');
        }
      }

      final metaPool = math.max(midTotal, adopted + metaRemain);
      final vPool = math.max(vTotal, embedded + vRemain);
      final lyricPool =
          math.max(lyricTotal, lyricEmbedded + lyricRemain);
      final summary = stalls.isEmpty
          ? '补全完成 · 采纳 $adopted / $metaPool · 封面 $covered · '
              '向量 $embedded/$vPool · 词向量 $lyricEmbedded/$lyricPool'
          : '补全中断 · ${stalls.join(' · ')}';
      _emit(_state.copyWith(
        running: false,
        currentTitle: '',
        stageCurrent: const {},
        lastSummary: summary,
      ));
      onDiagnostic?.call(
        stalls.isEmpty ? '补全' : '补全中断',
        stalls.isEmpty
            ? '完成 · 采纳 $adopted / $metaPool · 封面 $covered · '
                '向量 $embedded / $vPool · 词向量 $lyricEmbedded / $lyricPool'
            : stalls.join(' · '),
      );
    } on Object catch (e, st) {
      _emit(_state.copyWith(
        running: false,
        currentTitle: '',
        stageCurrent: const {},
        lastSummary: '补全中断：$e',
      ));
      onDiagnostic?.call('补全', e, st);
    }
  }

  static Map<String, String> _without(
    Map<String, String> src,
    List<String> keys,
  ) =>
      {
        for (final e in src.entries)
          if (!keys.contains(e.key)) e.key: e.value,
      };
}
