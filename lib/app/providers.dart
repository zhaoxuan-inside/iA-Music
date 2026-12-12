/// 组合根（宪章：app/ 是全仓库唯一允许 new 具体实现的地方）。
///
/// db / Port 适配器 / 服务 / 插件与收集的装配都在这里（测试用 overrides
/// 注入 fake）。state 层经本文件拿 db 与服务——数据层类型（行类/状态枚举）
/// 也从这里中继，state 不直接 import data。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../base/network/cover_fetch_adapter.dart';
import '../base/audio/just_audio_engine_adapter.dart';
import '../base/codec/media_codec_chromaprint_adapter.dart';
import '../base/network/lrclib_adapter.dart';
import '../base/codec/metadata_reader_adapter.dart';
import 'config/asr_config.dart';
import 'config/collect_config.dart';
import '../base/storage/database.dart';
import '../base/storage/model_store.dart';
import '../abstract/contracts/asr_port.dart';
import '../abstract/contracts/cover_port.dart';
import '../abstract/contracts/embedding_port.dart';
import '../abstract/contracts/engine_port.dart';
import '../abstract/contracts/fingerprint_port.dart';
import '../abstract/contracts/lyrics_port.dart';
import '../abstract/contracts/metadata_port.dart';
import '../base/ml/litert_whisper_adapter.dart';
import '../base/ml/litert_yamnet_adapter.dart';
import '../abstract/plugin_core/default_plugins.dart';
import '../abstract/plugin_core/plugin_registry.dart';
import '../abstract/plugin_core/plugin_runtime.dart';
import '../base/js/quickjs_plugin_runtime.dart';
import '../base/network/acoustid_client.dart';
import '../service/capabilities/cover_plugin.dart';
import '../service/capabilities/cover_plugins_adapter.dart';
import '../service/capabilities/domain_plugins.dart';
import '../service/capabilities/lrclib_plugin.dart';
import '../service/capabilities/recognize_plugin.dart';
import '../service/capabilities/yamnet_plugin.dart';
import '../service/collect/collect_service.dart';
import '../service/collect/source_plugins.dart';
import '../abstract/media/cover_chain.dart';
import '../service/enrich/enrichment_service.dart';
import '../abstract/media/query_nlp.dart';
import '../base/storage/log_file_writer.dart';
import '../abstract/media/lyrics_pipeline.dart';
import '../service/playback/playback_service.dart';
import '../service/library/root_watcher.dart';
import '../service/library/scan_service.dart';
import '../abstract/repository/collect_repository.dart';
import '../abstract/repository/library_repository.dart';
import '../abstract/repository/model_repository.dart';
import '../abstract/repository/playlist_repository.dart';
import '../abstract/repository/vector_repository.dart';
import '../abstract/settings/settings_service.dart';
import '../ui-service/shared/diagnostics_state.dart';
import 'config/acoustid_config.dart';
import 'config/embedding_config.dart';

/// 公共行类型经 abstract/repository 中继，上层禁止接触 IaDatabase 或 DAO。
export '../abstract/repository/library_repository.dart'
    show
        CollectStatusCol,
        CollectTaskRow,
        HistoryItem,
        LibraryRepository,
        ModelFileRow,
        RepositoryRoot;
export '../abstract/repository/collect_repository.dart' show CollectRepository;
export '../abstract/repository/model_repository.dart' show ModelRepository;
export '../abstract/repository/playlist_repository.dart' show PlaylistRepository;
export '../abstract/repository/vector_repository.dart' show VectorRepository;

final dbProvider = Provider<IaDatabase>((ref) {
  final db = IaDatabase(openAppDatabase());
  ref.onDispose(db.close);
  return db;
});

final libraryRepoProvider =
    Provider<LibraryRepository>((ref) => LibraryRepository(ref.watch(dbProvider)));

final playlistRepoProvider = Provider<PlaylistRepository>(
    (ref) => PlaylistRepository(ref.watch(dbProvider)));

final vectorRepoProvider =
    Provider<VectorRepository>((ref) => VectorRepository(ref.watch(dbProvider)));

final collectRepoProvider =
    Provider<CollectRepository>((ref) => CollectRepository(ref.watch(dbProvider)));

final modelRepoProvider =
    Provider<ModelRepository>((ref) => ModelRepository(ref.watch(dbProvider)));

final metadataPortProvider =
    Provider<MetadataPort>((ref) => const MetadataReaderAdapter());

final engineProvider = Provider<EnginePort>((ref) {
  final engine = JustAudioEngineAdapter();
  ref.onDispose(engine.dispose);
  return engine;
});

final lyricSearchProvider = Provider<LyricTextSearchPort>((ref) {
  final adapter = LrclibAdapter();
  ref.onDispose(adapter.dispose);
  return adapter;
});

final coverFetchProvider = Provider<CoverFetchPort>((ref) {
  final adapter = CoverFetchAdapter();
  ref.onDispose(adapter.dispose);
  return adapter;
});

final settingsServiceProvider =
    Provider<SettingsService>((ref) => SettingsService(ref.watch(dbProvider).settingsDao));

/// 追踪日志文件写入器（`<logs>/trace.log`，≤100MB 滚动）。
final logFileWriterProvider = FutureProvider<LogFileWriter>((ref) async {
  final dirs = await ref.watch(cacheDirsProvider.future);
  return LogFileWriter(dir: dirs.logs);
});

/// 应用私有目录集（covers / lyrics 兜底缓存 + plugins 插件根目录 + logs 日志）。
class CacheDirs {
  const CacheDirs({
    required this.covers,
    required this.lyrics,
    required this.plugins,
    required this.logs,
    required this.models,
  });

  final String covers;
  final String lyrics;

  /// 插件根目录（registry.json / `<id>`/main.js / `<id>`/kv.json）。
  final String plugins;

  /// 日志目录（trace.log，≤100MB 滚动）。
  final String logs;

  /// 推理模型目录（ModelStore 在线下载落盘；data 层文件管理域）。
  final String models;
}

final cacheDirsProvider = FutureProvider<CacheDirs>((ref) async {
  final support = await getApplicationSupportDirectory();
  // 目录要显式创建：Dart 的文件写入不自动建父目录，缺目录时写入会失败。
  final dirs = CacheDirs(
    covers: '${support.path}${Platform.pathSeparator}covers',
    lyrics: '${support.path}${Platform.pathSeparator}lyrics',
    plugins: '${support.path}${Platform.pathSeparator}plugins',
    logs: '${support.path}${Platform.pathSeparator}logs',
    models: '${support.path}${Platform.pathSeparator}models',
  );
  await Directory(dirs.covers).create(recursive: true);
  await Directory(dirs.lyrics).create(recursive: true);
  await Directory(dirs.plugins).create(recursive: true);
  await Directory(dirs.logs).create(recursive: true);
  await Directory(dirs.models).create(recursive: true);
  return dirs;
});

/// 安装包版本元数据（pubspec version 的构建产物 versionName/versionCode）。
/// 关于页展示用——不再手写同步常量（曾连续 13 个发版漂移显示 v0.0.4）。
final packageInfoProvider = FutureProvider<PackageInfo>(
    (ref) => PackageInfo.fromPlatform());

// ── 插件域装配（自 state/plugin_providers.dart 迁入）──────────────────

/// 市场索引 URL（可指向自建仓库；默认空 = 未配置市场）。
const String marketUrlKey = 'plugins.market.url';

final pluginRegistryProvider = FutureProvider<PluginRegistry>((ref) async {
  final dirs = await ref.watch(cacheDirsProvider.future);
  final registry = PluginRegistry(dir: dirs.plugins);
  // 默认插件就位（幂等；版本升级覆盖；用户卸载过的跳过）
  final skipRaw =
      await ref.watch(settingsServiceProvider).getString(defaultUninstalledKey) ??
          '[]';
  final skip = (jsonDecode(skipRaw) as List?)
          ?.whereType<String>()
          .toSet() ??
      const <String>{};
  await ensureDefaultPlugins(registry, skip);
  return registry;
});

final pluginRuntimeProvider = FutureProvider<PluginRuntimePort>((ref) async {
  return QuickJsPluginRuntime(
      registry: await ref.watch(pluginRegistryProvider.future),
      // 插件沙箱 IA.log 归口：全系统错误/日志统一进关于页日志模块
      onPluginLog: (id, line) => unawaited(ref
          .read(traceLogProvider.notifier)
          .record('插件 · $id', line)));
});

// ── 收集域装配（自 state/collect_providers.dart 迁入）──────────────────

/// 音频源插件门面（QuickJS 运行时 + 注册表之上的契约封装；内置直链源
/// builtin.direct 同表参与路由——提取 = 插件管线，直链只是其中一个内置源）。
final sourcePluginsProvider = FutureProvider<SourcePlugins>((ref) async {
  final registry = await ref.watch(pluginRegistryProvider.future);
  final runtime = await ref.watch(pluginRuntimeProvider.future);
  final settings = ref.watch(settingsServiceProvider);
  return SourcePlugins(registry, runtime,
      // 每源搜索词前/后缀：用户配置（settings KV）优先，缺省用内置
      // 默认（仅 B站默认补「分p」——分P采集提示是它的站内策略）。
      affixOf: (id) async {
        final raw = await settings.getString('plugins.search.affix.$id');
        if (raw != null && raw.isNotEmpty) {
          try {
            final j = jsonDecode(raw) as Map<String, dynamic>;
            return ('${j['p'] ?? ''}', '${j['s'] ?? ''}');
          } on Object {
            // 坏配置回退默认
          }
        }
        return kDefaultSearchAffixes[id] ?? ('', '');
      },
      // 插件 match 抛错（崩/超时）→ 日志可见，不再伪装成「无法识别」
      onMatchError: (id, e, st) => unawaited(
          ref.read(diagnosticsProvider.notifier).record('插件路由 · $id', e, st)));
});

/// 收集执行服务（依赖扫描服务做下载后的真实入库）。
final collectRunnerProvider = FutureProvider<CollectRunner>((ref) async {
  final scan = ref.watch(scanServiceProvider);
  final dirs = await ref.watch(cacheDirsProvider.future);
  final sources = await ref.watch(sourcePluginsProvider.future);
  return CollectRunner(
    ref.watch(libraryRepoProvider),
    ref.watch(collectRepoProvider),
    ref.watch(playlistRepoProvider),
    scan,
    cacheDir: dirs.lyrics,
    sources: sources,
      // 单任务失败原因不再蒸发：错误原文进日志追踪（任务行另有 errorText）
      onTaskError: (title, e, st) => unawaited(
          ref.read(diagnosticsProvider.notifier).record('提取 · $title', e, st)),
      onTaskSoftError: (source, e) =>
          unawaited(ref.read(diagnosticsProvider.notifier).record(source, e)));
});

// ── 内容链路（封面 / 歌词 / 扫描 / 播放 / 补全）────────────────────────

final coverChainProvider = FutureProvider<CoverChain>((ref) async {
  final dirs = await ref.watch(cacheDirsProvider.future);
  final registry = await ref.watch(pluginRegistryProvider.future);
  final runtime = await ref.watch(pluginRuntimeProvider.future);
  final fetcher = PluginCoverFetchAdapter(
    registry: registry,
    runtime: runtime,
    onPluginError: (id, e, [st]) => unawaited(
        ref.read(diagnosticsProvider.notifier).record('封面插件 · $id', e, st)),
  );
  ref.onDispose(fetcher.dispose);
  return CoverChain(
    db: ref.watch(dbProvider),
    metadata: ref.watch(metadataPortProvider),
    fetcher: fetcher,
    cacheDir: dirs.covers,
  );
});

final lyricsPipelineProvider = FutureProvider<LyricsPipeline>((ref) async {
  final dirs = await ref.watch(cacheDirsProvider.future);
  return LyricsPipeline(
    db: ref.watch(dbProvider),
    metadata: ref.watch(metadataPortProvider),
    lyrics: ref.watch(lyricSearchProvider),
    cacheDir: dirs.lyrics,
  );
});

final scanServiceProvider = Provider<ScanService>((ref) {
  return ScanService(ref.watch(libraryRepoProvider));
});

final playbackServiceProvider = Provider<PlaybackService>((ref) {
  final service = PlaybackService(
    engine: ref.watch(engineProvider),
    library: ref.watch(libraryRepoProvider),
    playlists: ref.watch(playlistRepoProvider),
    settings: ref.watch(settingsServiceProvider),
    // 播放域故障不再蒸发：恢复/装载失败（冷启动播放钮无反应这类）进诊断
    onError: (source, e, [st]) => unawaited(
        ref.read(diagnosticsProvider.notifier).record(source, e, st)),
  );
  ref.onDispose(service.dispose);
  return service;
});

final rootWatcherProvider = Provider<RootWatcher>((ref) {
  final library = ref.watch(libraryRepoProvider);
  final scan = ref.watch(scanServiceProvider);
  final watcher = RootWatcher(
    library,
    // 文件变更增量扫描：失败归属到扫描域日志（曾经是野错误漂进「未捕获」）
    (rootId, rootPath) {
      unawaited(() async {
        try {
          await scan.scanRoot(rootId, rootPath);
        } on Object catch (e, st) {
          unawaited(ref
              .read(diagnosticsProvider.notifier)
              .record('扫描 · watcher 增量', e, st));
        }
      }());
    },
    onWatchError: (rootPath, e, st) => unawaited(
        ref.read(diagnosticsProvider.notifier).record('根目录监听 · $rootPath', e, st)),
  );
  ref.onDispose(watcher.dispose);
  return watcher;
});

/// 音频指纹端口（MediaCodec 解码 + chromaprint FFI；原生库缺失 → null）。
final fingerprintPortProvider = FutureProvider<FingerprintPort?>((ref) async {
  return MediaCodecChromaprintAdapter();
});

/// 模型文件仓库（data 层文件管理域：在线下载/校验/落盘/登记的唯一管理面）。
final modelStoreProvider = FutureProvider<ModelStore>((ref) async {
  final dirs = await ref.watch(cacheDirsProvider.future);
  return ModelStore(ref.watch(dbProvider), dirs.models);
});

/// 全部登记模型（存储页模型管理列表；就绪记账面实时流）。
final modelFilesProvider =
    StreamProvider<List<ModelFileRow>>((ref) {
  return ref.watch(modelRepoProvider).watchAll();
});

/// 当前生效的嵌入模型标识（向量池/向量行的 model 列口径）。
/// 内置 yamnet-1024-v1；手动更换的自定义模型按 `custom-<hash8>` 切换。
final activeModelIdProvider = FutureProvider<String>((ref) async {
  final settings = ref.watch(settingsServiceProvider);
  final custom = await settings.getString(kEmbeddingModelActiveKey);
  return (custom == null || custom.isEmpty) ? kEmbeddingModel : custom;
});

/// 嵌入模型路径就绪位：按当前生效 id 解析——登记行直读；内置模型缺登记
/// 时走 资产出位 → 在线兜底（发行包自带，正常零下载）。自定义模型文件
/// 丢失 → null（端口不可用，诊断可见，恢复内置即愈）。
final embeddingModelPathProvider = FutureProvider<String?>((ref) async {
  final store = await ref.watch(modelStoreProvider.future);
  final mid = await ref.watch(activeModelIdProvider.future);
  final row = await store.readyModel(mid);
  if (row != null && File(row.filePath).existsSync()) {
    return row.filePath;
  }
  if (mid != kEmbeddingModel) {
    return null; // 自定义模型文件被删 → 端口不可用（存储页可恢复内置）
  }
  final settings = ref.watch(settingsServiceProvider);
  final urlOverride = await settings.getString(kEmbeddingModelUrlKey);
  try {
    // 内置资产出位（一次性幂等，正常零下载）→ 在线兜底（资产缺失面）。
    // 资产用 .zbin 扩展名（APK 内 DEFLATE 压缩交付——.tflite 会命中
    // AGP 默认 noCompress 名单存原样，白占安装包体积；运行时经
    // rootBundle 读字节流，压缩与否对加载零影响）。
    final bundled = await store.ensureBundled(
      id: kEmbeddingModel,
      loadBytes: () async => (await rootBundle
              .load('assets/models/yamnet.zbin'))
          .buffer
          .asUint8List(),
      expectedSha256: kEmbeddingModelSha256,
      sizeBytes: kEmbeddingModelBytes,
    );
    if (bundled != null) {
      return bundled;
    }
    return await store.ensureReady(
      id: kEmbeddingModel,
      url: (urlOverride == null || urlOverride.isEmpty)
          ? kEmbeddingModelUrl
          : urlOverride,
      sha256: kEmbeddingModelSha256,
      sizeBytes: kEmbeddingModelBytes,
    );
  } on Object catch (e) {
    // 下载/校验失败原文进诊断（data 层不碰日志域，组合根中继）
    unawaited(ref.read(diagnosticsProvider.notifier).record('模型下载', e));
    return null;
  }
});

/// 音频嵌入端口（LiteRT + YAMNet 推理；模型文件管理在 data 层 ModelStore，
/// 经 resolveModel 回调接线——inference 不知存储与下载的存在）。
/// 不可用链：模型未下载/下载失败/原生侧缺失/模型装载失败 → null，
/// 补全管线按「端口不可用」会话级禁用向量轮，下一轮 runOnce 重试。
final embeddingPortProvider = FutureProvider<EmbeddingPort?>((ref) async {
  return LitertYamnetAdapter(
      resolveModel: () async {
        try {
          final path = await ref.read(embeddingModelPathProvider.future);
          if (path != null) {
            return path;
          }
          // 解析失败**不能留在缓存里**：FutureProvider 会把 null 缓存到会话
          // 结束——此后每轮向量批都拿到同一个 null，向量永远零进度（下载
          // 恢复也不自愈）。失败即失效，下一轮 runOnce 重算重试。
          ref.invalidate(embeddingModelPathProvider);
          return null;
        } on Object catch (e) {
          ref.invalidate(embeddingModelPathProvider);
          unawaited(ref.read(diagnosticsProvider.notifier).record('模型下载', e));
          return null;
        }
      },
      // 端口级不可用的真实原因进诊断（真机排障锚点）
      onUnavailable: (reason) => unawaited(ref
          .read(diagnosticsProvider.notifier)
          .record('向量端口', StateError(reason))));
});

/// 当前生效的语音识别模型标识（默认 whisper-tiny-v1；自定义为 `asr-custom-<hash8>`）。
final activeAsrModelIdProvider = FutureProvider<String>((ref) async {
  final settings = ref.watch(settingsServiceProvider);
  final custom = await settings.getString(kAsrModelActiveKey);
  return (custom == null || custom.isEmpty) ? kAsrDefaultModel : custom;
});

final asrModelPathProvider = FutureProvider<String?>((ref) async {
  final store = await ref.watch(modelStoreProvider.future);
  final mid = await ref.watch(activeAsrModelIdProvider.future);
  final row = await store.readyModel(mid);
  if (row != null && File(row.filePath).existsSync()) {
    return row.filePath;
  }
  if (mid != kAsrDefaultModel) {
    return null;
  }
  try {
    return await store.ensureBundled(
      id: kAsrDefaultModel,
      loadBytes: () async =>
          (await rootBundle.load(kAsrAssetPath)).buffer.asUint8List(),
      expectedSha256: kAsrModelSha256,
      sizeBytes: kAsrModelBytes,
    );
  } on Object catch (e) {
    unawaited(ref.read(diagnosticsProvider.notifier).record('语音模型', e));
    return null;
  }
});

final asrVocabPathProvider = FutureProvider<String?>((ref) async {
  final store = await ref.watch(modelStoreProvider.future);
  final row = await store.readyModel(kAsrVocabId);
  if (row != null && File(row.filePath).existsSync()) {
    return row.filePath;
  }
  try {
    return await store.ensureBundled(
      id: kAsrVocabId,
      loadBytes: () async =>
          (await rootBundle.load(kAsrVocabAssetPath)).buffer.asUint8List(),
      expectedSha256: kAsrVocabSha256,
      sizeBytes: kAsrVocabBytes,
    );
  } on Object catch (e) {
    unawaited(ref.read(diagnosticsProvider.notifier).record('语音词表', e));
    return null;
  }
});

final asrPortProvider = FutureProvider<AsrPort?>((ref) async {
  return LitertWhisperAdapter(
    resolveModel: () async {
      final path = await ref.read(asrModelPathProvider.future);
      if (path == null) ref.invalidate(asrModelPathProvider);
      return path;
    },
    resolveVocab: () async {
      final path = await ref.read(asrVocabPathProvider.future);
      if (path == null) ref.invalidate(asrVocabPathProvider);
      return path;
    },
    onUnavailable: (reason) => unawaited(ref
        .read(diagnosticsProvider.notifier)
        .record('语音识别', StateError(reason))),
  );
});

/// AcoustID 查询客户端。
final acoustidClientProvider = Provider<AcoustidClient>(
    (ref) => AcoustidClient(apiKey: kAcoustidClientKey));

// ── 内置域插件（recognize/lrclib/cover/yamnet + direct）────────────────
// docs/PLUGIN.md §3.1 能力族谱的宿主内实现面：平台知识/端点归插件对象
//（各自自检目标服务/资源），宿主管调度与纪律（health 门、报错进日志）。
// 不进插件中心——插件页只列文件式外挂插件。

final recognizePluginProvider = FutureProvider<RecognizePlugin>((ref) async {
  return RecognizePlugin(
    fingerprintPort: await ref.watch(fingerprintPortProvider.future),
    acoustid: ref.watch(acoustidClientProvider),
  );
});

final lrclibPluginProvider = Provider<LrclibPlugin>((ref) {
  return LrclibPlugin(port: ref.watch(lyricSearchProvider));
});

final coverPluginProvider = FutureProvider<CoverPlugin>((ref) async {
  return CoverPlugin(chain: await ref.watch(coverChainProvider.future));
});

final yamnetPluginProvider = FutureProvider<YamnetPlugin>((ref) async {
  return YamnetPlugin(
    port: await ref.watch(embeddingPortProvider.future),
    resolveModel: () async {
      final path = await ref.read(embeddingModelPathProvider.future);
      if (path == null) {
        ref.invalidate(embeddingModelPathProvider);
      }
      return path;
    },
  );
});

final domainPluginsProvider = FutureProvider<DomainPlugins>((ref) async {
  return DomainPlugins(
    recognize: await ref.watch(recognizePluginProvider.future),
    lrclib: ref.watch(lrclibPluginProvider),
    cover: await ref.watch(coverPluginProvider.future),
    yamnet: await ref.watch(yamnetPluginProvider.future),
  );
});

/// 元数据反向重建服务：指纹优先链（真·内容识别）→ NLP+网络搜索回退链。
final enrichmentServiceProvider = FutureProvider<EnrichmentService>((ref) async {
  final dirs = await ref.watch(cacheDirsProvider.future);
  final caps = await ref.watch(domainPluginsProvider.future);
  return EnrichmentService(
      ref.watch(libraryRepoProvider),
      ref.watch(vectorRepoProvider),
      ref.watch(lyricSearchProvider),
      cacheDir: dirs.lyrics,
      nlp: const QueryNlp(),
      fingerprintPort: caps.recognize.fingerprintPort,
      embeddingPort: caps.yamnet.port,
      acoustid: caps.recognize.acoustid,
      coverChain: caps.cover.chain,
      resolveModel: () async {
        final path = await ref.read(embeddingModelPathProvider.future);
        if (path == null) {
          ref.invalidate(embeddingModelPathProvider);
        }
        return path;
      },
      asrPort: await ref.watch(asrPortProvider.future),
      capabilities: caps);
});
