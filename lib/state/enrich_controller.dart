/// 补全域 UI 状态：元数据反向重建（音频指纹/在线匹配 → 写回）的运行进度。
///
/// 由扫描完成后自动驱动（ScanController）与「收集 · 补全」手动按钮触发。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../domain/entities/track.dart';
import 'diagnostics.dart';
import 'process_failures.dart';

class EnrichState {
  const EnrichState({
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

  /// 各阶段独立「当前处理歌名」（键 = 阶段标签）——元数据五阶段共用
  /// 一条识别链（同一首歌），封面/向量各有独立任务。歌曲处理页磁贴
  /// 按阶段取自己的歌名，向量批推进时不再被元数据歌名遮蔽。
  final Map<String, String> stageCurrent;

  final String lastSummary;

  EnrichState copyWith({
    bool? running,
    bool? paused,
    int? done,
    int? total,
    String? currentTitle,
    Map<String, String>? stageCurrent,
    String? lastSummary,
  }) =>
      EnrichState(
        running: running ?? this.running,
        paused: paused ?? this.paused,
        done: done ?? this.done,
        total: total ?? this.total,
        currentTitle: currentTitle ?? this.currentTitle,
        stageCurrent: stageCurrent ?? this.stageCurrent,
        lastSummary: lastSummary ?? this.lastSummary,
      );
}

class EnrichController extends Notifier<EnrichState> {
  bool _paused = false;

  /// 暂停补全轮次（当前单首完成后退出循环）。
  void pause() {
    _paused = true;
    if (state.running) {
      state = state.copyWith(running: false, paused: true);
    } else {
      state = state.copyWith(paused: true);
    }
  }

  @override
  EnrichState build() {
    // keepAlive：本 provider 唯一的监听者是「歌曲处理」页——离开页面
    // 即销毁会让补全循环随 notifier 静默死亡（曾表现为只补 ~100 首就
    // 「队列空闲」）。补全是后台长任务，生命周期与页面解耦。
    ref.keepAlive();
    return const EnrichState();
  }

  /// 启动续跑 / 扫描与收集入库后的按需补全：运行中或两池皆空一律 no-op
  /// ——空池直接 runOnce 会跑出假的「补全中断 0/0」。两池 = 元数据池
  /// （needsMeta）+ 向量池（无当前模型向量）；向量池只在嵌入端口可用时
  /// 参与守卫——端口缺失的环境（测试宿主/模型损坏）不该每轮空转。
  Future<void> resumeIfNeeded() async {
    if (state.running) {
      return;
    }
    final db = ref.read(dbProvider);
    final pending = await db.libraryDao.countNeedsEnrichment();
    if (pending > 0) {
      await runOnce();
      return;
    }
    // 元数据清空 ≠ 无事可做——封面/向量是独立任务，各自有池就续跑。
    final covers = await db.libraryDao.countWithoutCover();
    if (covers > 0) {
      await runOnce();
      return;
    }
    final svc = await ref.read(enrichmentServiceProvider.future);
    final hasVectors = svc.embeddingPort != null &&
        await db.vectorDao.countWithoutVector(
                model: await ref.read(activeModelIdProvider.future)) >
            0;
    final hasLyricVectors = await db.vectorDao.countWithoutLyricVector() > 0;
    if (!hasVectors && !hasLyricVectors) {
      return;
    }
    await runOnce();
  }

  /// 跑一轮补全：**各阶段独立任务，交错推进**——每轮 元数据一批 → 封面
  /// 一批 → 向量一批；各阶段自有池/进度/收摊记账，互不阻塞（元数据池再
  /// 大，封面/向量也从第一轮就推进；任一阶段整批零进展只收摊该阶段，不
  /// 炸整轮）。元数据五阶段（歌名/歌词/歌手/专辑/音轨）按一首歌一条链推
  /// 进——同一识别产物，拆开调度只会重复网络往返。
  /// [reset] = 手动「开始补全」：先清零连续失败计数，无产出行重获重试
  /// （扫描驱动的自动轮不重置，避免网络不可用时无限原地打转）。
  Future<void> runOnce({bool reset = false}) async {
    if (state.running) {
      return;
    }
    _paused = false;
    state = state.copyWith(
        running: true,
        paused: false,
        done: 0,
        total: 0,
        currentTitle: '',
        stageCurrent: const {},
        lastSummary: '');
    try {
      final svc = await ref.read(enrichmentServiceProvider.future);
      final db = ref.read(dbProvider);
      final library = db.libraryDao;
      if (reset) {
        await library.resetForRetry();
        svc.capabilities.yamnet
          ..disabled = false
          ..resetHealth();
      }

      // ── 阶段任务开池（各自独立记账）──
      final midTotal = await library.countNeedsEnrichment();
      state = state.copyWith(total: midTotal);
      final cTotal = await library.countWithoutCover();
      final hasPort = svc.embeddingPort != null;
      final mid = await ref.read(activeModelIdProvider.future);
      final vTotal =
          hasPort ? await db.vectorDao.countWithoutVector(model: mid) : 0;

      var adopted = 0;
      var covered = 0;
      var embedded = 0;
      var lyricEmbedded = 0;
      var metaActive = midTotal > 0;
      var coverActive = svc.coverChain != null && cTotal > 0;
      var vectorActive = hasPort && vTotal > 0;
      var modelReady = !hasPort; // 无端口即无需前置解析
      final stalls = <String>[];

      // 池账记账（防重扫漂移出负数）：midTotal/vTotal/lyricTotal 是开池
      // 快照，跑批中途扫描会往池里加新行（曾把「已推进」打成 -1135/76
      // 的负数）。改用累计处理数 + 各池实时余量口径：done = 累计处理，
      // total = 累计处理 + 池余——池只增不减时两者单调，重扫加池时
      // total 跟随变大，差值永不出负。
      var metaDone = 0;
      var metaRemain = midTotal;
      var vRemain = vTotal;

      // 词向量池（宿主侧纯计算，无模型依赖）：有歌词 ∩ 无词向量 ∩ 失败<3
      final lyricTotal = await db.vectorDao.countWithoutLyricVector();
      var lyricRemain = lyricTotal;
      var lyricActive = lyricTotal > 0;

      // 每轮：元数据一批 → 封面一批 → 向量一批 → 词向量一批；全部收摊或
      // 200 轮封顶（每阶段最多 200 批 × 20 = 4000 首，单轮处理量与旧口径
      // 同级）。
      for (var round = 0;
          !_paused &&
              round < 200 &&
              (metaActive || coverActive || vectorActive || lyricActive);
          round++) {
        // ── 元数据批：一首歌一条链（指纹 → 文字回退），产物覆盖五阶段
        if (metaActive) {
          final remainBefore = await library.countNeedsEnrichment();
          // 本批进度基准 = 累计处理 + 当前池余（快照口径在重扫加池时会把
          // done/total 差值打成负数，见上记账注释）。
          state = state.copyWith(total: metaDone + remainBefore);
          final (ok, processed) = await svc.enrichPending(
            limit: 20,
            // 逐曲推进：累计处理数 + 本批完成数；批后以池余校准。
            // 元数据五阶段共用一条识别链——同一首歌喂给全部五个阶段。
            onProgress: (title, batchDone, _) => state = state.copyWith(
                currentTitle: title,
                done: metaDone + batchDone,
                stageCurrent: {
                  ...state.stageCurrent,
                  '歌名': title,
                  '歌词': title,
                  '歌手': title,
                  '专辑': title,
                  '音轨': title,
                }),
            onError: (title, e, stages) {
              unawaited(ref
                  .read(diagnosticsProvider.notifier)
                  .record('补全 · $title', e));
              unawaited(ref
                  .read(enrichFailuresProvider.notifier)
                  .record(stages.join('·'), title, e));
            },
            onSoftError: (source, e) => unawaited(
                ref.read(diagnosticsProvider.notifier).record(source, e)),
          );
          adopted += ok;
          metaDone += processed;
          final remain = await library.countNeedsEnrichment();
          metaRemain = remain;
          state = state.copyWith(
              done: metaDone,
              total: math.max(metaDone + remain, state.total),
              stageCurrent: _without(state.stageCurrent,
                  remain == 0 ? _metaStages : const <String>[]));
          if (processed == 0) {
            // 整批零完成：全部抛错——该阶段收摊（曲目留池待重试），其余
            // 阶段照常推进，不再像旧口径那样炸掉整轮。
            metaActive = false;
            state = state.copyWith(
                stageCurrent: _without(state.stageCurrent, _metaStages));
            stalls.add(
                '元数据中断：连续失败（网络不可用或文件不可读？）池内仍剩 $remain 首待补全');
          } else if (remain == 0) {
            metaActive = false;
          }
        }
        // ── 封面批：决议链批量化（内嵌/同名图先试，在线段限速兜底）；
        // 全失败曲目不记账（在线失败只冷却）→ 整批无进展即收摊
        if (coverActive) {
          final before = await library.countWithoutCover();
          final (cOk, cProcessed) = await svc.coverPending(
            limit: 20,
            onProgress: (title, _, _) => state = state.copyWith(
                currentTitle: title,
                stageCurrent: {...state.stageCurrent, '封面': title}),
          );
          covered += cOk;
          final after = await library.countWithoutCover();
          if (cProcessed == 0 || after >= before || after == 0) {
            coverActive = false;
            state = state.copyWith(
                stageCurrent: _without(state.stageCurrent, const ['封面']));
          }
        }
        // ── 向量批：模型就绪前置显式解析（失败该阶段收摊给明原因），
        // 再逐批嵌入落账
        if (vectorActive) {
          if (!modelReady) {
            final modelPath = await svc.resolveModelOnce();
            if (modelPath == null) {
              vectorActive = false;
              stalls.add('向量中断：嵌入模型不可用（下载失败或源不可达？）');
              unawaited(ref.read(diagnosticsProvider.notifier).record(
                  '向量中断', StateError('嵌入模型不可用（下载失败或源不可达）')));
              continue;
            }
            modelReady = true;
          }
          final before = await db.vectorDao.countWithoutVector(model: mid);
          final (vOk, vProcessed) = await svc.embedPending(
            limit: 20,
            modelId: mid,
            onProgress: (title, _, _) => state = state.copyWith(
                currentTitle: title,
                stageCurrent: {...state.stageCurrent, '歌曲表征': title}),
            onError: (title, e, stages) {
              unawaited(ref
                  .read(diagnosticsProvider.notifier)
                  .record('补全向量 · $title', e));
              unawaited(ref
                  .read(enrichFailuresProvider.notifier)
                  .record(stages.join('·'), title, e));
            },
            onSoftError: (source, e) => unawaited(
                ref.read(diagnosticsProvider.notifier).record(source, e)),
          );
          embedded += vOk;
          final after = await db.vectorDao.countWithoutVector(model: mid);
          vRemain = after; // 池余实时账（汇总分母用，防重扫加池失真）
          if (vProcessed == 0 || after >= before || after == 0) {
            vectorActive = false;
            state = state.copyWith(
                stageCurrent: _without(state.stageCurrent, const ['歌曲表征']));
            if (vProcessed == 0 && before > 0) {
              vRemain = after;
              stalls.add(
                  '向量中断：嵌入端口不可用或连续失败，池内仍剩 $after 首未算');
            }
          }
        }
        // ── 词向量批：宿主侧纯计算（无模型/无网络），有词的曲目补词域
        // 向量——歌词相似电台的数据面。
        if (lyricActive) {
          final before = await db.vectorDao.countWithoutLyricVector();
          final (lOk, lProcessed) = await svc.lyricVectorPending(
            limit: 20,
            onProgress: (title, _, _) => state = state.copyWith(
                currentTitle: title,
                stageCurrent: {...state.stageCurrent, '歌词表征': title}),
            onSoftError: (source, e) => unawaited(
                ref.read(diagnosticsProvider.notifier).record(source, e)),
          );
          lyricEmbedded += lOk;
          final after = await db.vectorDao.countWithoutLyricVector();
          lyricRemain = after;
          if (lProcessed == 0 || after >= before || after == 0) {
            lyricActive = false;
            state = state.copyWith(
                stageCurrent: _without(state.stageCurrent, const ['歌词表征']));
            if (lProcessed == 0 && before > 0) {
              stalls.add('词向量中断：连续失败（歌词文件缺失或不可读？）池内仍剩 $after 首未算');
            }
          }
        }
      }

      // 向量收尾诊断：池口径（vector_attempts<3）耗尽但仍有缺口 = 剩余
      // 曲目全部连续失败暂出池——诚实列出缺口与翻案路径（元数据失败不
      // 再毒化向量池后，这里只可能是向量自身的解码/推理失败）。
      if (hasPort) {
        final vGap = await db.vectorDao.countAliveWithoutVector(model: mid);
        if (vGap > 0) {
          stalls.add(
              '向量中断：还差 $vGap 首未算——全部连续失败暂出池，「重试全部失败项」可翻案');
        }
      }

      // ── 汇总：全部收摊——无中断原因 = 完成；有 = 诚实中断（列明停了哪些阶段）
      // 分母取「开池快照 ∨ 累计处理+池余」较大者：池静态时维持原口径，
      // 跑批中途重扫加池也不失真（快照只会偏小）。
      final metaPool = math.max(midTotal, adopted + metaRemain);
      final vPool = math.max(vTotal, embedded + vRemain);
      final lyricPool =
          math.max(lyricTotal, lyricEmbedded + lyricRemain);
      final summary = stalls.isEmpty
          ? '补全完成 · 采纳 $adopted / $metaPool · 封面 $covered · '
              '向量 $embedded/$vPool · 词向量 $lyricEmbedded/$lyricPool'
          : '补全中断 · ${stalls.join(' · ')}';
      state = state.copyWith(
          running: false,
          currentTitle: '',
          stageCurrent: const {},
          lastSummary: summary);
      // 轮次汇总进日志（与「补全中断」对称；单曲成败各有独立记录）
      unawaited(ref.read(diagnosticsProvider.notifier).record(
          stalls.isEmpty ? '补全' : '补全中断',
          stalls.isEmpty
              ? '完成 · 采纳 $adopted / $metaPool · 封面 $covered · '
                  '向量 $embedded / $vPool · 词向量 $lyricEmbedded / $lyricPool'
              : stalls.join(' · ')));
    } on Object catch (e, st) {
      state = state.copyWith(
          running: false,
          currentTitle: '',
          stageCurrent: const {},
          lastSummary: '补全中断：$e');
      unawaited(
          ref.read(diagnosticsProvider.notifier).record('补全', e, st));
    }
  }
}

/// 元数据五阶段标签（同一识别链的产物覆盖面；与 DAO 阶段口径一致）。
const List<String> _metaStages = ['歌名', '歌词', '歌手', '专辑', '音轨'];

/// 从映射里摘除一组键（收摊时清掉对应阶段的「当前歌名」）。
Map<String, String> _without(Map<String, String> src, List<String> keys) => {
      for (final e in src.entries)
        if (!keys.contains(e.key)) e.key: e.value,
    };

final enrichProvider = NotifierProvider<EnrichController, EnrichState>(
    EnrichController.new);

/// 补全阶段进度（歌名/歌词/封面/歌手，持久化于 tracks 行，跨重启不从头）。
/// 向量行的 model 口径随当前生效模型——手动更换后阶段流自动重建。
final enrichStagesProvider = StreamProvider<List<EnrichStage>>((ref) async* {
  final mid = await ref.watch(activeModelIdProvider.future);
  yield* ref
      .watch(dbProvider)
      .libraryDao
      .watchEnrichStages(embeddingModel: mid);
});
