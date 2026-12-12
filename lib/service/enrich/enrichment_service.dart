/// 元数据反向重建服务：对缺元数据的曲目，用 时长锚定 + 在线歌词库匹配
/// 反向得到 歌名/歌手/歌词 并写回曲目行。
///
/// 策略（诚实边界）：
/// * 匹配依据 = 文件名线索 + 音频时长（±3s）——真·音频指纹（chromaprint）
///   需原生库，列入二期；误匹配风险由保守采纳策略控制：
///   仅当候选唯一且时长吻合才采纳。
/// * 匹配成功 → 歌名/歌手写回曲目行 + 歌词入 LyricsMeta（kind=online，缓存文件）。
/// * 已尝试但未匹配的曲目标记 enrichedAt，避免无限重试。
library;

import 'dart:io';
import 'dart:typed_data';

import '../../abstract/contracts/asr_port.dart';
import '../../abstract/contracts/embedding_port.dart';
import '../../abstract/contracts/fingerprint_port.dart';
import '../../abstract/contracts/lyrics_port.dart';
import '../../abstract/media/cover_chain.dart';
import '../../abstract/media/lyric_vector.dart';
import '../../abstract/media/query_nlp.dart';
import '../../abstract/media/title_normalizer.dart';
import '../../abstract/models/track.dart';
import '../../abstract/network/acoustid_gateway.dart';
import '../../abstract/repository/library_repository.dart';
import '../../abstract/repository/vector_repository.dart';
import '../../app/config/embedding_config.dart';
import '../capabilities/domain_plugins.dart';

class EnrichmentService {
  EnrichmentService(this._library, this._vectors, this._lyrics,
      {required this.cacheDir,
      this.nlp = const QueryNlp(),
      this.fingerprintPort,
      this.embeddingPort,
      this.acoustid,
      this.coverChain,
      this.resolveModel,
      this.asrPort,
      DomainPlugins? capabilities})
      : capabilities = capabilities ??
            DomainPlugins.defaults(
              fingerprintPort: fingerprintPort,
              acoustid: acoustid,
              lyrics: _lyrics,
              coverChain: coverChain,
              embeddingPort: embeddingPort,
              resolveModel: resolveModel,
            );

  final LibraryRepository _library;
  final VectorRepository _vectors;
  final LyricTextSearchPort _lyrics;
  final String cacheDir;

  /// 歌词端口透传（内置 lrclib 插件的底层端口面；测试/诊断用）。
  LyricTextSearchPort get lyricsPort => _lyrics;

  /// 本地 NLP：分词/去噪/构造候选搜索词。
  final QueryNlp nlp;

  /// 内置域插件（recognize/lrclib/cover/yamnet）——补全各阶段的能力面
  /// 与自检纪律（direct 走提取管道，不经本服务）。未显式注入时按原始
  /// 端口兜底装配（探针恒健康，测试/旧装配确定性不碰网络）。
  final DomainPlugins capabilities;

  /// 真·内容识别链：音频指纹 → AcoustID（不依赖文字线索）。
  final FingerprintPort? fingerprintPort;
  final AcoustidClient? acoustid;

  /// 音频嵌入链（声音相似电台的数据面；null = 不跑向量轮）。
  final EmbeddingPort? embeddingPort;

  /// 封面决议链（四级按需决议；null = 不跑封面轮）。
  final CoverChain? coverChain;

  /// 推理模型路径解析。
  final Future<String?> Function()? resolveModel;

  /// 本地语音识别端口（歌词兜底：本地/在线均无歌词时尝试音频转文字）。
  final AsrPort? asrPort;

  /// 指纹识别过滤缓存（trackId → 匹配结果，null = 未命中）。
  final Map<int, AcoustidMatch?> _fpCache = {};

  /// 过滤后待补全歌词的曲目队列（由元数据阶段投递，与 歌名/歌手/专辑/音轨 解耦）。
  final List<({Track track, String title, String artist, String? cachedLrc})>
      _lyricsQueue = [];

  void clearSessionFilterCache() {
    _fpCache.clear();
    _lyricsQueue.clear();
  }

  /// 阶段 1：指纹识别过滤（产出 trackId → AcoustidMatch? 供元数据队列消费）。
  Future<(int, int)> fingerprintPending({
    int limit = 20,
    void Function(String currentTitle, int done, int total)? onProgress,
    void Function(String source, Object error)? onSoftError,
  }) async {
    final pending = await _library.needsEnrichment(limit: limit);
    var matched = 0;
    var processed = 0;
    for (final t in pending) {
      if (_fpCache.containsKey(t.id)) continue;
      onProgress?.call(t.title, processed, pending.length);
      final match =
          await capabilities.recognize.identify(t, onSoftError: onSoftError);
      _fpCache[t.id] = match;
      if (match != null) matched++;
      processed++;
    }
    return (matched, processed);
  }

  /// 阶段 2：处理指纹过滤后的队列（歌名 / 歌手 / 专辑 / 音轨写回；歌词投递独立队列）。
  Future<(int, int)> applyFilteredMetadataPending({
    int limit = 20,
    void Function(String currentTitle, int done, int total)? onProgress,
    void Function(String title, Object error, List<String> stages)? onError,
    void Function(String source, Object error)? onSoftError,
    void Function(String title, double progress, String stepLabel)? onStep,
  }) async {
    final lrclibHealthy = await capabilities.lrclib.health();
    final pending = await _library.needsEnrichment(limit: limit);
    var ok = 0;
    var completed = 0;
    for (final t in pending) {
      onProgress?.call(t.title, completed, pending.length);
      onStep?.call(t.title, 0.25, '过滤匹配');
      try {
        final fnNo = t.trackNo > 0 ? null : leadingTrackNo(_fileBase(t.path));
        final match = _fpCache.containsKey(t.id)
            ? _fpCache[t.id]
            : await capabilities.recognize.identify(t, onSoftError: onSoftError);
        if (match != null) {
          onStep?.call(t.title, 0.75, '写回曲库');
          await _library.applyEnrichment(
              id: t.id,
              title: match.title,
              artist: match.artist,
              album: match.album.isNotEmpty ? match.album : null,
              trackNo: match.trackNo > 0 ? match.trackNo : fnNo);
          if (match.album.isEmpty && t.album.isEmpty) {
            onSoftError?.call('专辑补全 · ${t.title}',
                StateError('指纹已匹配（${match.title}），但未返回专辑信息'));
          }
          if (match.trackNo <= 0 && fnNo == null && t.trackNo <= 0) {
            onSoftError?.call('音轨补全 · ${t.title}',
                StateError('指纹已匹配（${match.title}），但未获取到音轨号'));
          }
          _lyricsQueue.add((
            track: t,
            title: match.title,
            artist: match.artist,
            cachedLrc: null,
          ));
          ok++;
          onStep?.call(t.title, 1.0, '完成');
          completed++;
          continue;
        }
        if (!lrclibHealthy) {
          onSoftError?.call('补全元数据批',
              StateError('「${capabilities.lrclib.name}」自检未通过：文字回退暂停'));
          continue;
        }
        final queries =
            nlp.buildQueries(rawTitle: t.title, fileName: _fileBase(t.path));
        if (queries.isEmpty) {
          await _library.applyEnrichment(
              id: t.id, title: t.title, artist: t.artist, trackNo: fnNo);
          _lyricsQueue.add((
            track: t,
            title: t.title,
            artist: t.artist,
            cachedLrc: null,
          ));
          onSoftError?.call(
              '歌词/元数据补全 · ${t.title}', StateError('无法从歌名或文件名提取有效检索词'));
          onStep?.call(t.title, 1.0, '完成');
          completed++;
          continue;
        }
        onStep?.call(t.title, 0.55, '在线匹配');
        final votes = <String, int>{};
        final meta = <String, LrcMatch>{};
        for (final q in queries) {
          final ms = await capabilities.lrclib.searchMatches(q);
          for (final m in ms) {
            if (t.durationMs > 0 &&
                (m.durationMs - t.durationMs).abs() > 3000) {
              continue;
            }
            final key = '${m.trackName}|${m.artistName}';
            votes[key] = (votes[key] ?? 0) + 1;
            meta[key] = m;
            if ((votes[key] ?? 0) >= 3) break;
          }
          if (votes.isNotEmpty &&
              votes.values.reduce((a, b) => a > b ? a : b) >= 3) {
            break;
          }
        }
        if (votes.isEmpty) {
          await _library.applyEnrichment(
              id: t.id, title: t.title, artist: t.artist, trackNo: fnNo);
          _lyricsQueue.add((
            track: t,
            title: t.title,
            artist: t.artist,
            cachedLrc: null,
          ));
          onSoftError?.call('歌词/元数据补全 · ${t.title}',
              StateError('在线歌词库未匹配到结果（已检索 ${queries.length} 组关键词）'));
          onStep?.call(t.title, 1.0, '完成');
          completed++;
          continue;
        }
        var bestKey = '';
        var bestVotes = -1;
        votes.forEach((k, v) {
          if (v > bestVotes) {
            bestVotes = v;
            bestKey = k;
          }
        });
        final best = meta[bestKey]!;
        final newTitle = best.trackName.isNotEmpty ? best.trackName : t.title;
        final newArtist = best.artistName.isNotEmpty ? best.artistName : t.artist;
        onStep?.call(t.title, 0.85, '写回曲库');
        await _library.applyEnrichment(
            id: t.id, title: newTitle, artist: newArtist, trackNo: fnNo);
        if (t.album.isEmpty) {
          onSoftError?.call(
              '专辑补全 · ${t.title}', StateError('指纹未匹配，文字检索不含专辑信息'));
        }
        final lrc =
            best.syncedLrc.trim().isNotEmpty ? best.syncedLrc : best.plainLrc;
        _lyricsQueue.add((
          track: t,
          title: newTitle,
          artist: newArtist,
          cachedLrc: lrc,
        ));
        ok++;
        onStep?.call(t.title, 1.0, '完成');
        completed++;
      } on Object catch (e) {
        onError?.call(t.title, e, [
          '歌名',
          if (t.artist.isEmpty) '歌手',
          '歌词',
        ]);
        await _library.bumpEnrichAttempts(t.id);
      }
    }
    return (ok, completed);
  }

  /// 阶段 3：独立歌词队列（在线歌词 → 本地 .lrc → Whisper 音频转文字）。
  Future<(int, int)> lyricsPending({
    void Function(String currentTitle, int done, int total)? onProgress,
    void Function(String source, Object error)? onSoftError,
    void Function(String title, double progress, String stepLabel)? onStep,
  }) async {
    if (_lyricsQueue.isEmpty) return (0, 0);
    final batch = List.of(_lyricsQueue);
    _lyricsQueue.clear();
    final lrclibHealthy = await capabilities.lrclib.health();
    var ok = 0;
    var done = 0;
    for (final item in batch) {
      final t = item.track;
      onProgress?.call(t.title, done, batch.length);
      onStep?.call(t.title, 0.25, '检索歌词');
      try {
        var lrc = item.cachedLrc;
        if ((lrc == null || lrc.trim().isEmpty) && lrclibHealthy) {
          final hit = await capabilities.lrclib.getByFields(
              title: item.title,
              artist: item.artist,
              durationMs: t.durationMs);
          lrc = hit == null
              ? null
              : (hit.syncedLrc.trim().isNotEmpty
                  ? hit.syncedLrc
                  : hit.plainLrc);
        }
        if (lrc != null && lrc.trim().isNotEmpty) {
          onStep?.call(t.title, 0.85, '保存歌词');
          await _saveLyrics(t.id, lrc);
          ok++;
        } else if (await _adoptLocalSidecar(t)) {
          ok++;
        } else {
          onStep?.call(t.title, 0.55, '音频转文字');
          if (await _tryAsrFallback(t, onSoftError: onSoftError)) {
            ok++;
          } else {
            onSoftError?.call('歌词补全 · ${t.title}',
                StateError('未找到在线/本地歌词，语音识别未产出文本'));
          }
        }
        onStep?.call(t.title, 1.0, '完成');
      } on Object catch (e) {
        onSoftError?.call('歌词补全 · ${t.title}', e);
      }
      done++;
    }
    return (ok, done);
  }

  /// 处理一轮待补全曲目（顺序；每首独立成败）。
  ///
  /// 返回 (采纳成功数, 完成数)：完成 = 本轮真正写回/标记过的曲目数
  /// （匹配成功、无候选、无匹配都算）；抛错曲目不计完成——未写回就留在
  /// 待补全池，由调用方裁决（整轮零完成时中断，避免原地打转）。
  /// [onProgress] 上报 (当前曲, 本轮已完成, 本轮总数)，供 UI 进度展示；
  /// [onError] 单曲硬失败回调（带错误原文 + 该曲仍待结论的阶段名——失败
  /// 列表按此标类型；needsMeta 曲的歌名/歌词必在池中，歌手仅在歌手空时）。
  Future<(int, int)> enrichPending(
      {int limit = 20,
      void Function(String currentTitle, int done, int total)? onProgress,
      void Function(String title, Object error, List<String> stages)? onError,
      void Function(String source, Object error)? onSoftError,
      void Function(String title, double progress, String stepLabel)? onStep}) async {
    if (!await capabilities.lrclib.health()) {
      onSoftError?.call('补全元数据批',
          StateError('「${capabilities.lrclib.name}」自检未通过：元数据批暂停服务'));
      return (0, 0);
    }
    await fingerprintPending(
        limit: limit, onProgress: onProgress, onSoftError: onSoftError);
    final (ok, completed) = await applyFilteredMetadataPending(
      limit: limit,
      onProgress: onProgress,
      onError: onError,
      onSoftError: onSoftError,
      onStep: onStep,
    );
    await lyricsPending(onSoftError: onSoftError, onStep: onStep);
    return (ok, completed);
  }

  String _fileBase(String path) {
    final name = path.substring(path.lastIndexOf('/') + 1);
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /// ── 封面轮：决议链批量化（按需链的批处理面） ────────────────────────

  /// 处理一轮待补封面曲目：coverFor 内部即四级决议（缓存位→内嵌→同名图→
  /// 在线限速），成功写回 coverPath。全失败曲目不记账（在线失败只冷却），
  /// 池不缩 → 调用方按「整批无进展」收摊，下一轮 runOnce 自然重试。
  /// 返回 (拿到封面数, 已决议数)。
  Future<(int, int)> coverPending(
      {int limit = 20,
      void Function(String currentTitle, int done, int total)? onProgress,
      void Function(String source, Object error)? onSoftError,
      void Function(String title, double progress, String stepLabel)? onStep}) async {
    if (capabilities.cover.chain == null) {
      return (0, 0);
    }
    // 在线探测失败时不阻断整批：降级为 allowOnline: false，继续提取本地内嵌/同名封面。
    final allowOnline = await capabilities.cover.health();
    if (!allowOnline) {
      onSoftError?.call('补全封面批',
          StateError('在线封面服务暂不可用，本轮仅提取本地内嵌与同名封面'));
    }
    final pending = await _library.coverPending(limit: limit);
    var ok = 0;
    var done = 0;
    for (final t in pending) {
      onProgress?.call(t.title, done, pending.length);
      onStep?.call(t.title, 0.30, '本地/在线检索');
      final f = await capabilities.cover.coverFor(t, allowOnline: allowOnline);
      onStep?.call(t.title, 0.90, '缓存落盘');
      if (f != null) {
        ok++;
      }
      onStep?.call(t.title, 1.0, '完成');
      done++;
    }
    return (ok, done);
  }

  /// ── 向量轮：音频嵌入（声音相似电台的数据面） ────────────────────────

  /// 处理一轮待算向量曲目（顺序；每首独立成败）。
  ///
  /// 池 = 存活 ∩ 无当前 model 向量 ∩ attempts<3（vector_dao.poolForVector）。
  /// 成功 → upsertVector（打 vectorAt，跨重启续算）；抛错 → bumpVectorAttempts
  /// （≥3 暂出池，与元数据补全同款）。返回 (成功数, 完成数)——语义与
  /// [enrichPending] 一致：零完成时调用方诚实中断，不空转。
  /// 端口级不可用（null / MissingPluginException / 原生 model 错误码）→
  /// 会话级禁用 + (0, 0)。
  /// 嵌入模型就绪解析（向量轮前置；null = 模型不可用——调用方诚实中断）。
  /// 委托 builtin.yamnet 插件（模型文件就是该插件的目标资源，就绪位即
  /// 健康位）。未注入 resolveModel（测试假端口）→ 恒就绪。
  Future<String?> resolveModelOnce() => capabilities.yamnet.resolveModelPath();

  Future<(int, int)> embedPending(
      {int limit = 20,
      String? modelId,
      void Function(String currentTitle, int done, int total)? onProgress,
      void Function(String title, Object error, List<String> stages)? onError,
      void Function(String source, Object error)? onSoftError,
      void Function(String title, double progress, String stepLabel)? onStep}) async {
    final yamnet = capabilities.yamnet;
    if (!await yamnet.health()) {
      // builtin.yamnet 自检未通过（端口缺失/模型未就绪/会话级禁用）：
      // 向量批快速短路不空转——调用方按 (0,0) 诚实中断并给出中断原因。
      onSoftError?.call('补全向量轮',
          StateError('「${yamnet.name}」自检未通过：向量轮暂停服务'));
      return (0, 0);
    }
    final mid = modelId ?? kEmbeddingModel;
    final pending =
        await _vectors.poolForVector(model: mid, limit: limit);
    var ok = 0;
    var completed = 0;
    for (final t in pending) {
      onProgress?.call(t.title, completed, pending.length);
      onStep?.call(t.title, 0.25, '解码与声学推理');
      try {
        final emb = await yamnet.embed(t.path, durationMs: t.durationMs);
        if (emb == null) {
          // 端口级不可用：插件已置位会话级禁用（原生侧缺失/模型装载失败）
          // ——只记一次软失败，不逐曲刷屏、不消耗重试计数。
          onSoftError?.call(
              '补全向量轮禁用（嵌入端口不可用） · ${t.title}',
              StateError('embedding port unavailable'));
          break;
        }
        onStep?.call(t.title, 0.80, '向量落库');
        if (emb.vector.length != kEmbeddingDim || emb.dim != kEmbeddingDim) {
          throw Exception('嵌入维度不符：${emb.vector.length}');
        }
        final f = Float32List.fromList(emb.vector);
        await _vectors.upsertVector(
          trackId: t.id,
          model: mid,
          dim: kEmbeddingDim,
          vec: Uint8List.sublistView(f),
        );
        onStep?.call(t.title, 1.0, '完成');
        ok++;
        completed++;
      } on Object catch (e) {
        // 单曲失败不阻断整轮：向量独立记账 +1（≥3 暂出池，与元数据
        // enrich_attempts 分账——元数据失败不得毒化向量池），vectorAt
        // 不打——进度条如实停在未处理，待重试。
        onError?.call(t.title, e, ['向量']);
        await _vectors.bumpVectorAttempts(t.id);
      }
    }
    return (ok, completed);
  }

  /// ── 歌词向量轮：词域主题嵌入（歌词相似电台的数据面） ────────────────

  /// 处理一轮待算词向量曲目（宿主侧纯计算，无模型无网络；每首独立成败）。
  ///
  /// 池 = 有歌词（lyrics_meta 真词记账）∩ 无 kind='lyrics' 向量 ∩ 向量
  /// 失败 <3（vector_dao.poolForLyricVector）。读 lrc 文件 → 词域哈希
  /// 嵌入（256 维）→ upsertVector(kind: 'lyrics')。文件缺失/解析失败 →
  /// bumpVectorAttempts（≥3 暂出池——歌词被用户删除的曲目不再空转）。
  /// 返回 (成功数, 完成数)，语义与 [embedPending] 一致。
  Future<(int, int)> lyricVectorPending(
      {int limit = 20,
      void Function(String currentTitle, int done, int total)? onProgress,
      void Function(String source, Object error)? onSoftError,
      void Function(String title, double progress, String stepLabel)? onStep}) async {
    final pending = await _vectors.poolForLyricVector(limit: limit);
    var ok = 0;
    var completed = 0;
    for (final t in pending) {
      onProgress?.call(t.title, completed, pending.length);
      onStep?.call(t.title, 0.25, '读取歌词');
      try {
        final meta = await _library.lyricsMetaOf(t.id);
        final path = meta?.lrcPath;
        if (path == null || !File(path).existsSync()) {
          throw Exception('歌词文件缺失：$path');
        }
        final lrc = await File(path).readAsString();
        onStep?.call(t.title, 0.65, '词域嵌入');
        final vec = lyricEmbedding(lrc);
        onStep?.call(t.title, 0.85, '向量落库');
        await _vectors.upsertVector(
          trackId: t.id,
          model: kLyricVectorModel,
          dim: kLyricEmbeddingDim,
          vec: Uint8List.sublistView(vec),
          kind: 'lyrics',
        );
        onStep?.call(t.title, 1.0, '完成');
        ok++;
        completed++;
      } on Object catch (e) {
        // 单曲失败不阻断整轮：向量独立记账（≥3 暂出池）
        onSoftError?.call('补全词向量 · ${t.title}', e);
        await _vectors.bumpVectorAttempts(t.id);
      }
    }
    return (ok, completed);
  }

  Future<bool> _tryAsrFallback(Track t,
      {void Function(String source, Object error)? onSoftError}) async {
    final port = asrPort;
    if (port == null) return false;
    try {
      final text = await port.transcribeToLrc(t.path, durationMs: t.durationMs);
      if (text == null || text.trim().isEmpty) return false;
      await _saveLyrics(t.id, text);
      return true;
    } on Object catch (e) {
      onSoftError?.call('语音识别 · ${t.title}', e);
      return false;
    }
  }

  Future<bool> _adoptLocalSidecar(Track t) async {
    final dot = t.path.lastIndexOf('.');
    final sidecar = '${dot < 0 ? t.path : t.path.substring(0, dot)}.lrc';
    final f = File(sidecar);
    if (!f.existsSync()) return false;
    try {
      final text = await f.readAsString();
      if (text.trim().isEmpty) return false;
      await _library.upsertLyricsMeta(
        trackId: t.id,
        kind: 'sidecar',
        lrcPath: f.path,
      );
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _saveLyrics(int trackId, String lrc) async {
    if (lrc.trim().isEmpty) {
      return;
    }
    final f = File('$cacheDir/lyrics_enriched_$trackId.lrc');
    await f.writeAsString(lrc, flush: true);
    await _library.upsertLyricsMeta(
      trackId: trackId,
      kind: 'online',
      lrcPath: f.path,
    );
  }
}
