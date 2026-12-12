/// 收集域状态：任务流 / 提取任务提交门面 / 音频源登录态。
///
/// 具体实现（SourcePlugins / CollectRunner）的装配在组合根
/// app/providers.dart——本文件只有 provider 与 Ref 持有的 API 门面。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/collect_config.dart';
import '../../app/providers.dart';
import '../../service/collect/download_guard.dart';
import '../../service/collect/source_plugins.dart';
import '../shared/diagnostics_state.dart';
import '../enrich/enrich_state.dart';
import '../plugins/plugin_state.dart';
import '../settings/scan_state.dart';

/// UI 可见的收集域服务类型（UI 禁 import services——类型经 state 门面）。
export '../../service/collect/source_plugins.dart' show SourcePluginHandle;

/// 收集任务实时流（提取进度子页的数据源）。
final collectTasksProvider = StreamProvider(
    (ref) => ref.watch(collectRepoProvider).watchAll());

/// 登录态/插件变更信号：登录、退出、装/卸插件后 bump。
class SourceEpoch extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final sourceEpochProvider = NotifierProvider<SourceEpoch, int>(SourceEpoch.new);

/// 单个音频源的就绪面：站点健康（插件自检）+ 登录态 + 是否需要登录。
/// 搜索页按 开启+健康+（无需登录 ∥ 已登录）筛参与源；插件页信息面显示
/// 可用状态。健康检查与插件沙箱内的服务门共用缓存（通过 90s/未通过 30s）。
class SourceReadiness {
  const SourceReadiness({
    required this.healthy,
    required this.loggedIn,
    required this.needsAuth,
    this.error,
  });

  final bool healthy;
  final bool loggedIn;
  final bool needsAuth;
  final Object? error;

  /// 能否参与聚合搜索：站点健康且（无需登录 ∥ 已登录）。
  bool get searchable => healthy && (!needsAuth || loggedIn);

  /// 可用状态文案（信息面展示）。
  String get statusLabel => !healthy
      ? (error != null ? '不可用 · $error' : '不可用')
      : (needsAuth && !loggedIn ? '待登录' : '可用');
}

final sourceReadinessProvider =
    FutureProvider.family<SourceReadiness, String>((ref, pluginId) async {
  ref.watch(sourceEpochProvider);
  ref.watch(pluginsProvider);
  final handles = await ref.watch(sourceHandlesProvider.future);
  final h = handles.where((x) => x.id == pluginId).firstOrNull;
  if (h == null) {
    return const SourceReadiness(
        healthy: false, loggedIn: false, needsAuth: false);
  }
  final results = await Future.wait([
    h.checkHealth(),
    h.authKind(),
    h.authStatus(),
  ]);
  final healthy = results[0] as bool;
  final kind = results[1] as String? ?? 'none';
  final auth = results[2] as ({bool loggedIn, String account});
  return SourceReadiness(
    healthy: healthy,
    loggedIn: auth.loggedIn,
    needsAuth: kind != 'none',
    error: healthy ? null : h.blockReason,
  );
});

/// 已启用的音频源插件（插件页增删/启停后由 pluginsProvider 变更触发重扫）。
final sourceHandlesProvider = FutureProvider<List<SourcePluginHandle>>((ref) async {
  ref.watch(sourceEpochProvider);
  ref.watch(pluginsProvider);
  final sources = await ref.watch(sourcePluginsProvider.future);
  sources.onAvailabilityChanged = () => Future.microtask(() {
        if (ref.mounted) {
          ref.read(sourceEpochProvider.notifier).bump();
        }
      });
  return sources.enabled();
});

/// 登录态 family（登录/退出即时刷新；凭据在插件沙箱里，宿主只见状态）。
class SourceAuthStatus {
  const SourceAuthStatus({required this.loggedIn, required this.account});

  final bool loggedIn;
  final String account;
}

final sourceAuthStatusProvider =
    FutureProvider.family<SourceAuthStatus, String>((ref, pluginId) async {
  ref.watch(sourceEpochProvider);
  // 安装/启停/卸载即时刷新（pluginsProvider 状态变化也是登录态变更通道）
  ref.watch(pluginsProvider);
  final handles = await ref.watch(sourceHandlesProvider.future);
  final h = handles.where((x) => x.id == pluginId).firstOrNull;
  if (h == null) {
    return const SourceAuthStatus(loggedIn: false, account: '');
  }
  final st = await h.authStatus();
  return SourceAuthStatus(loggedIn: st.loggedIn, account: st.account);
});

/// 登录方式（qr / cookie / none）——收集页按它决定打开哪种登录页。
final sourceAuthKindProvider =
    FutureProvider.family<String, String>((ref, pluginId) async {
  ref.watch(sourceEpochProvider);
  // 安装/启停/卸载即时刷新（bump 之外的通道）
  ref.watch(pluginsProvider);
  final handles = await ref.watch(sourceHandlesProvider.future);
  final h = handles.where((x) => x.id == pluginId).firstOrNull;
  if (h == null) {
    return 'none';
  }
  return await h.authKind() ?? 'none';
});

/// 提交时预览出的子曲目（分P/合集条目）。index 1-based，与运行时
/// `#ia-track=N` pin 对齐。
class SourcePreviewTrack {
  const SourcePreviewTrack({
    required this.index,
    required this.id,
    required this.title,
    required this.artist,
  });

  final int index;
  final String id;
  final String title;
  final String artist;
}

/// 一条链接的提交时预览：来源 + 干净 URL + 子曲目清单。
/// [baseUrl] 已剥 pin 片段——勾选入队时以它为 pin 构造基座。
class SourcePreview {
  const SourcePreview({
    required this.source,
    required this.baseUrl,
    required this.url,
    required this.title,
    required this.artist,
    required this.tracks,
  });

  final String source;
  final String baseUrl;
  final String url;
  final String title;
  final String artist;
  final List<SourcePreviewTrack> tracks;
}

/// 提取任务提交门面：UI 只经此入队与驱动，不触 data 层类型。
class CollectTasksApi {
  CollectTasksApi(this._ref);

  final Ref _ref;

  CollectRepository get _collect => _ref.read(collectRepoProvider);

  /// URL → 来源路由：逐个启用插件问 match()，不认领时按直链音频启发式；
  /// 都不认 → null（调用方提示无法识别）。
  Future<String?> routeSource(String url) async {
    final sources = await _ref.read(sourcePluginsProvider.future);
    final hit = await sources.routeUrl(url);
    if (hit != null) {
      return hit;
    }
    if (url.startsWith('http') &&
        RegExp(r'\.(mp3|m4a|flac|wav|ogg|opus|aac)(\?|$)')
            .hasMatch(url.toLowerCase())) {
      return 'direct';
    }
    return null;
  }

  /// 提交时预览子曲目清单（多P 勾选的数据源）：路由到插件后 resolve 一次。
  /// 任何失败（不可路由/插件缺失/resolve 抛错/零或单曲目）→ null，
  /// 调用方回退直接入队（运行时行为不变）。resolve 重试一次与 runner
  /// 的 _resolveWithRetry 同口径——DNS 瞬态不该把用户打回「全量拆分」。
  Future<SourcePreview?> previewTracks(String url) async {
    final source = await routeSource(url);
    if (source == null || source == 'direct') {
      return null;
    }
    final handles = await _ref.read(sourceHandlesProvider.future);
    final handle =
        handles.where((x) => x.id == source).firstOrNull;
    if (handle == null) {
      return null;
    }
    final baseUrl = trackBaseUrl(url);
    final Map<String, Object?> meta;
    try {
      meta = await _resolveForPreview(handle, baseUrl);
    } on Object catch (e, st) {
      unawaited(_ref
          .read(diagnosticsProvider.notifier)
          .record('提取预览 · $source', e, st));
      return null;
    }
    final tracks = (meta['tracks'] as List<Object?>? ?? const [])
        .whereType<Map>()
        .map((m) => m.cast<String, Object?>())
        .toList(growable: false);
    if (tracks.length <= 1) {
      return null;
    }
    return SourcePreview(
      source: source,
      baseUrl: baseUrl,
      url: url,
      title: '${meta['title'] ?? ''}',
      artist: '${meta['artist'] ?? ''}',
      tracks: [
        for (var i = 0; i < tracks.length; i++)
          SourcePreviewTrack(
            index: i + 1,
            id: '${tracks[i]['id'] ?? ''}',
            title: '${tracks[i]['title'] ?? ''}',
            artist: '${tracks[i]['artist'] ?? ''}',
          ),
      ],
    );
  }

  /// resolve 一次（失败重试一次，两次都抛才上抛）——口径同
  /// collect_service._resolveWithRetry（resolve 是第一段网络触达）。
  Future<Map<String, Object?>> _resolveForPreview(
      SourcePluginHandle handle, String baseUrl) async {
    try {
      return await handle.resolve(baseUrl) ??
          (throw Exception('插件未返回元数据'));
    } on Object {
      await Future<void>.delayed(const Duration(seconds: 1));
      return await handle.resolve(baseUrl) ??
          (throw Exception('插件未返回元数据'));
    }
  }

  /// 勾选入队：子曲目按 pin 片段定点提取（runner 见 pin 跳过全量拆分）。
  /// 预填标题/歌手：任务列表即刻可读，且与 runner 自动拆分生成的任务
  /// 同键（url/title/artist 唯一）可去重。
  Future<void> enqueuePinned(SourcePreview p, SourcePreviewTrack t) {
    return enqueue(p.source, trackPinUrl(p.baseUrl, t.index),
        title: t.title, artist: t.artist);
  }

  /// 入队（来源：插件 id / direct；标题空由提取引擎运行时补全）。
  Future<void> enqueue(String source, String url,
      {String title = '', String artist = '', int? playlistId}) {
    return _collect.enqueue(
        source, url, title: title, artist: artist, playlistId: playlistId);
  }

  /// 驱动执行器跑一轮（异步、可重复调用）。
  Future<void> drive() async {
    // 发布目标是用户选定的音乐目录（共享存储）——分区存储下需要
    // 「所有文件访问」；未授予则本轮直接停（任务留在队列原样不动）。
    final granted =
        await _ref.read(scanProvider.notifier).ensureAudioPermission();
    if (!granted) {
      unawaited(_ref.read(diagnosticsProvider.notifier).record('提取',
          '存储权限未授予——系统设置里允许「所有文件访问」后重试'));
      return;
    }
    final runner = await _ref.read(collectRunnerProvider.future);
    try {
      final (processed, failed) = await runner.runOnce();
      // 轮次汇总进日志（失败明细由 onTaskError 逐条记录，不在此重复）
      if (processed > 0 || failed > 0) {
        unawaited(_ref
            .read(diagnosticsProvider.notifier)
            .record('提取', '本轮完成 $processed · 失败 $failed'));
      }
    } on Object catch (e, st) {
      // 队列执行的野错误必须收口：记入诊断，僵尸任务由下一轮回收重跑。
      unawaited(_ref
          .read(diagnosticsProvider.notifier)
          .record('收集队列', e, st));
    }
    // 队列清空即续跑补全：新入库的缺元数据件不等下次扫描/启动
    // （resumeIfNeeded 自带运行中/空池守卫，重复调用安全）。
    unawaited(_ref.read(enrichProvider.notifier).resumeIfNeeded());
  }

  /// 批量任务失败重试。
  Future<int> retryFailed() => _collect.retryFailed();

  /// 批量开始：恢复所有已暂停任务并驱动执行。
  Future<void> startAll() async {
    final rows = await _collect.watchAll().first;
    for (final r in rows) {
      if (r.status == CollectStatusCol.paused) {
        await _collect.resumeTask(r.id);
      }
    }
    await drive();
  }

  /// 批量暂停：暂停所有等待中与运行中任务。
  Future<void> pauseAll() async {
    final rows = await _collect.watchAll().first;
    for (final r in rows) {
      if (r.status == CollectStatusCol.pending ||
          r.status == CollectStatusCol.running) {
        await pauseTask(r.id);
      }
    }
  }

  /// 批量删除：删除当前所有提取任务记录。
  Future<void> deleteAll() async {
    final rows = await _collect.watchAll().first;
    for (final r in rows) {
      await deleteTask(r.id);
    }
  }

  /// 单任务暂停：pending/failed → paused（DAO）；running → 登记取消
  /// （下载泵检查点触发转 paused）并即时置 paused 反馈。
  Future<void> pauseTask(int id) async {
    final row = await _collect.taskById(id);
    if (row == null) {
      return;
    }
    if (row.status == CollectStatusCol.running) {
      (await _ref.read(collectRunnerProvider.future)).cancelTask(id);
    }
    await _collect.pauseTask(id);
  }

  /// 单任务开始/重试：回 pending 重新入队并驱动一轮。
  Future<void> startTask(int id) async {
    await _collect.resumeTask(id);
    await drive();
  }

  /// 删除任务：运行中先登记取消；记录行删除（音频/歌词文件不动）；
  /// 临时残留清理；GitHub 歌单未完成任务回减 pending 计数。
  Future<void> deleteTask(int id) async {
    final row = await _collect.taskById(id);
    if (row == null) {
      return;
    }
    if (row.status == CollectStatusCol.running) {
      (await _ref.read(collectRunnerProvider.future)).cancelTask(id);
    }
    if (row.playlistId != null && row.status != CollectStatusCol.done) {
      // 删除未完成的歌单任务：回减 pending 计数（仅成功路径减过）
      await _ref.read(playlistRepoProvider).decrementPending(row.playlistId!);
    }
    await _collect.deleteTask(id);
    final dirs = await _ref.read(cacheDirsProvider.future);
    await cleanupTaskTmp(dirs.lyrics, id);
  }

  /// 清理任务记录（done+failed 行；音频/歌词文件不动）。
  Future<int> clearFinished() async {
    final n = await _collect.clearFinished();
    if (n > 0) {
      unawaited(_ref
          .read(diagnosticsProvider.notifier)
          .record('提取', '已清理 $n 条任务记录'));
    }
    return n;
  }
}

final collectTasksApiProvider =
    Provider<CollectTasksApi>(CollectTasksApi.new);
