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

import 'package:drift/drift.dart';

import '../../app/config/embedding_config.dart';
import '../../base/storage/database.dart';
import '../../abstract/models/track.dart';
import '../../abstract/contracts/embedding_port.dart';
import '../../abstract/contracts/fingerprint_port.dart';
import '../../abstract/contracts/lyrics_port.dart';
import '../../base/network/acoustid_client.dart';
import '../capabilities/domain_plugins.dart';
import '../../abstract/media/cover_chain.dart';
import '../../abstract/media/lyric_vector.dart';
import '../../abstract/media/query_nlp.dart';
import '../../abstract/media/title_normalizer.dart';

class EnrichmentService {
  EnrichmentService(this._db, this._lyrics,
      {required this.cacheDir,
      this.nlp = const QueryNlp(),
      this.fingerprintPort,
      this.embeddingPort,
      this.acoustid,
      this.coverChain,
      this.resolveModel,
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

  final IaDatabase _db;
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

  /// 嵌入模型就绪解析（向量轮前置显式解析——下载失败给明确中断原因，
  /// 而非逐曲 embed 内部静默禁用）。null = 无需前置解析（测试假端口）。
  final Future<String?> Function()? resolveModel;

  LibraryDao get _library => _db.libraryDao;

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
      void Function(String source, Object error)? onSoftError}) async {
    // builtin.lrclib 批次级自检门：歌词库是识别链（指纹产物 + 文字链）的
    // 共同底座——不健康 → 元数据批快速短路不硬试，调用方按 (0,0) 诚实中断。
    if (!await capabilities.lrclib.health()) {
      onSoftError?.call('补全元数据批',
          StateError('「${capabilities.lrclib.name}」自检未通过：元数据批暂停服务'));
      return (0, 0);
    }
    final pending = await _library.needsEnrichment(limit: limit);
    var ok = 0;
    var completed = 0;
    for (final t in pending) {
      onProgress?.call(t.title, completed, pending.length);
      try {
        if (await _enrichOne(t, onSoftError: onSoftError)) {
          ok++;
        }
        completed++;
      } on Object catch (e) {
        // 单首失败不阻断整轮：硬失败计数 +1（≥3 暂出池），阶段时刻不打
        // ——进度条如实停在未处理，待手动重试或网络恢复。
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

  Future<bool> _enrichOne(Track t,
      {void Function(String source, Object error)? onSoftError}) async {
    // 音轨号种子：文件基名前导曲号（AcoustID releases 稀缺——提取件/
    // 无标签件的音轨号主要来自文件名本身）；已有曲号（tag/既往采纳）
    // 优先，种子只补空。
    final fnNo = t.trackNo > 0 ? null : leadingTrackNo(_fileBase(t.path));
    // 指纹优先链（builtin.recognize 插件）：真·音频内容识别——链内任何
    // 失败（key 无效/网络/无匹配）都在插件内收口为 null → 回退文字链，
    // 绝不炸掉整曲（否则文字链永远没机会跑，所有曲目全部卡死）。
    final match = await capabilities.recognize.identify(t,
        onSoftError: onSoftError);
    if (match != null) {
      // 歌词先取（用匹配元数据，不依赖库内写回；builtin.lrclib 插件）——
      // 网络失败在写回前抛出，曲目留池待重试。
      final hit = await capabilities.lrclib.getByFields(
          title: match.title,
          artist: match.artist,
          durationMs: t.durationMs);
      final lrc = hit == null
          ? null
          : (hit.syncedLrc.trim().isNotEmpty ? hit.syncedLrc : hit.plainLrc);
      // 专辑/音轨来自 AcoustID releases——有值采纳，无值传 null（保持
      // 原值，时刻照打：确认无也结案，与歌名行同语义）。
      await _library.applyEnrichment(
          id: t.id,
          title: match.title,
          artist: match.artist,
          album: match.album.isNotEmpty ? match.album : null,
          trackNo: match.trackNo > 0 ? match.trackNo : fnNo);
      if (lrc != null && lrc.trim().isNotEmpty) {
        await _saveLyrics(t.id, lrc);
      }
      return true;
    }
    // 回退链：本地 NLP 构造候选搜索词（文字线索）
    final queries =
        nlp.buildQueries(rawTitle: t.title, fileName: _fileBase(t.path));
    if (queries.isEmpty) {
      await _library.applyEnrichment(
          id: t.id, title: t.title, artist: t.artist, trackNo: fnNo);
      return false;
    }

    // 网络搜索 + 时长锚定 + 跨查询投票（同一 歌名|歌手 被多个查询命中=高置信）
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
        if ((votes[key] ?? 0) >= 3) {
          break;
        }
      }
      if (votes.isNotEmpty && votes.values.reduce((a, b) => a > b ? a : b) >= 3) {
        break;
      }
    }
    if (votes.isEmpty) {
      // 无匹配：保留归一化歌名，标记已尝试（enrichedAt），避免无限重试
      await _library.applyEnrichment(
          id: t.id, title: t.title, artist: t.artist, trackNo: fnNo);
      return false;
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

    await _library.applyEnrichment(
        id: t.id, title: newTitle, artist: newArtist, trackNo: fnNo);
    await _saveLyrics(
        t.id, best.syncedLrc.trim().isNotEmpty ? best.syncedLrc : best.plainLrc);
    return true;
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
      void Function(String source, Object error)? onSoftError}) async {
    // builtin.cover 批次级自检门（缓存位/内嵌/同名图不依赖网络，但在线
    // 段是主来源——不健康 → 封面批快速短路，下一轮 runOnce 自然重试）。
    if (!await capabilities.cover.health()) {
      onSoftError?.call('补全封面批',
          StateError('「${capabilities.cover.name}」自检未通过：封面批暂停服务'));
      return (0, 0);
    }
    if (capabilities.cover.chain == null) {
      return (0, 0);
    }
    final pending = await _library.coverPending(limit: limit);
    var ok = 0;
    var done = 0;
    for (final t in pending) {
      onProgress?.call(t.title, done, pending.length);
      final f = await capabilities.cover.coverFor(t);
      if (f != null) {
        ok++;
      }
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
      void Function(String source, Object error)? onSoftError}) async {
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
        await _db.vectorDao.poolForVector(model: mid, limit: limit);
    var ok = 0;
    var completed = 0;
    for (final t in pending) {
      onProgress?.call(t.title, completed, pending.length);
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
        if (emb.vector.length != kEmbeddingDim || emb.dim != kEmbeddingDim) {
          throw Exception('嵌入维度不符：${emb.vector.length}');
        }
        final f = Float32List.fromList(emb.vector);
        await _db.vectorDao.upsertVector(
          trackId: t.id,
          model: mid,
          dim: kEmbeddingDim,
          vec: Uint8List.sublistView(f),
        );
        ok++;
        completed++;
      } on Object catch (e) {
        // 单曲失败不阻断整轮：向量独立记账 +1（≥3 暂出池，与元数据
        // enrich_attempts 分账——元数据失败不得毒化向量池），vectorAt
        // 不打——进度条如实停在未处理，待重试。
        onError?.call(t.title, e, ['向量']);
        await _db.vectorDao.bumpVectorAttempts(t.id);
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
      void Function(String source, Object error)? onSoftError}) async {
    final pending = await _db.vectorDao.poolForLyricVector(limit: limit);
    var ok = 0;
    var completed = 0;
    for (final t in pending) {
      onProgress?.call(t.title, completed, pending.length);
      try {
        final meta = await _db.lyricsDao.metaOf(t.id);
        final path = meta?.lrcPath;
        if (path == null || !File(path).existsSync()) {
          throw Exception('歌词文件缺失：$path');
        }
        final lrc = await File(path).readAsString();
        final vec = lyricEmbedding(lrc);
        await _db.vectorDao.upsertVector(
          trackId: t.id,
          model: kLyricVectorModel,
          dim: kLyricEmbeddingDim,
          vec: Uint8List.sublistView(vec),
          kind: 'lyrics',
        );
        ok++;
        completed++;
      } on Object catch (e) {
        // 单曲失败不阻断整轮：向量独立记账（≥3 暂出池）
        onSoftError?.call('补全词向量 · ${t.title}', e);
        await _db.vectorDao.bumpVectorAttempts(t.id);
      }
    }
    return (ok, completed);
  }

  Future<void> _saveLyrics(int trackId, String lrc) async {
    if (lrc.trim().isEmpty) {
      return;
    }
    final f = File('$cacheDir/lyrics_enriched_$trackId.lrc');
    await f.writeAsString(lrc, flush: true);
    await _db.lyricsDao.upsert(
      trackId,
      LyricsMetaCompanion.insert(
        trackId: Value(trackId),
        kind: const Value('online'),
        lrcPath: Value(f.path),
      ),
    );
  }
}
