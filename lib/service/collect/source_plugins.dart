/// 音频源插件门面：宿主对 source 能力插件的唯一依赖面。
///
/// 枚举已启用且带 source 能力的插件；每个插件懒开一个沙箱会话，
/// 契约入口（docs/PLUGIN.md §3.2）封装成类型化方法。平台知识 100% 在
/// 插件里，本门面只做「会话管理 + JSON 形状对齐」（唯一宿主侧策略：
/// search 关键词默认补「分p」后缀，见 [SourcePluginHandle.search]）。
library;

import 'dart:async';

import 'package:ia_music/abstract/plugin_core/plugin_registry.dart';
import 'package:ia_music/abstract/plugin_core/plugin_runtime.dart';

import '../capabilities/direct_source.dart';
import 'source_contract.dart';

export 'source_contract.dart' show SourceContract;

/// 插件被对端拦截或自检不可用的原因分类。
enum PluginBlockKind {
  rateLimited,
  verificationFailed,
  authExpired,
  networkUnavailable,
}

/// 插件请求被对端拦截或不可用时抛出的熔断异常（调用方据此短路并暂停同源任务）。
class PluginBlockedException extends PluginInvokeException {
  const PluginBlockedException({
    required this.pluginId,
    required this.pluginName,
    required this.kind,
    required this.reasonLabel,
    required this.detail,
  }) : super('「$pluginName」$reasonLabel：$detail');

  final String pluginId;
  final String pluginName;
  final PluginBlockKind kind;
  final String reasonLabel;
  final String detail;
}

/// 单个插件的搜索回复：成功带 items；失败带 error（报错只进日志，
/// 不进 UI——UI 收到带 error 的回复按静默处理）。
class SourceSearchReply {
  const SourceSearchReply(
      this.pluginId, this.pluginName, this.items, this.error);

  final String pluginId;
  final String pluginName;
  final List<Map<String, Object?>> items;
  final Object? error;
}

class SourcePluginHandle implements SourceContract {
  SourcePluginHandle(this._runtime, this.plugin,
      {this.onAvailabilityChanged});

  final PluginRuntimePort _runtime;
  final InstalledPlugin plugin;
  void Function()? onAvailabilityChanged;

  Future<PluginSession>? _sessionFuture;

  /// 网络自检缓存（ok=站点可达，false=不健康不提供服务）：
  /// 通过 → 90s 内不再重测；未通过 → 30s 后重测（快速失败 ≠ 永久拉黑）。
  DateTime? _healthAt;
  bool _healthOk = true;
  PluginBlockKind? _blockKind;
  String? _blockReason;
  DateTime? _blockedUntil;

  /// 当前熔断不可用原因（冷却期内非空）。
  String? get blockReason {
    final until = _blockedUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      return _blockReason;
    }
    return null;
  }

  PluginBlockKind? get blockKind {
    final until = _blockedUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      return _blockKind;
    }
    return null;
  }

  /// 手动清除不可用/熔断状态并通知 UI 刷新。
  void resetHealth() {
    _healthAt = null;
    _healthOk = true;
    _blockKind = null;
    _blockReason = null;
    _blockedUntil = null;
    onAvailabilityChanged?.call();
  }

  void _trip(PluginBlockKind kind, String reason, Duration cooldown) {
    final now = DateTime.now();
    _healthOk = false;
    _healthAt = now;
    _blockKind = kind;
    _blockReason = reason;
    _blockedUntil = now.add(cooldown);
    onAvailabilityChanged?.call();
  }

  static PluginBlockKind? _classifyFailure(Object error) {
    final msg = error.toString().toLowerCase();
    if (msg.contains('429') ||
        msg.contains('too many') ||
        msg.contains('rate limit') ||
        msg.contains('频繁') ||
        msg.contains('频率') ||
        msg.contains('风控') ||
        msg.contains('-412') ||
        msg.contains('-799')) {
      return PluginBlockKind.rateLimited;
    }
    if (msg.contains('403') ||
        msg.contains('412') ||
        msg.contains('校验') ||
        msg.contains('签名') ||
        msg.contains('wbi') ||
        msg.contains('csrf') ||
        msg.contains('signature') ||
        msg.contains('captcha') ||
        msg.contains('forbidden')) {
      return PluginBlockKind.verificationFailed;
    }
    if (msg.contains('401') ||
        msg.contains('unauthorized') ||
        msg.contains('未登录') ||
        msg.contains('登录失效') ||
        msg.contains('-101')) {
      return PluginBlockKind.authExpired;
    }
    return null;
  }

  @override
  String get id => plugin.manifest.id;
  @override
  String get name => plugin.manifest.name;

  /// 会话懒开（失败清空可重试；插件文件被删/引擎缺失 → 调用报错）。
  Future<PluginSession> _ensureSession() async {
    _sessionFuture ??= _runtime.open(plugin);
    try {
      return await _sessionFuture!;
    } on Object {
      _sessionFuture = null;
      rethrow;
    }
  }

  Future<Object?> _call(String fn, List<Object?> args, {Duration? timeout}) async {
    final session = await _ensureSession();
    return session.call(fn, args, timeout: timeout);
  }

  Future<Map<String, Object?>?> _callMap(String fn, List<Object?> args,
      {Duration? timeout}) async {
    final r = await _call(fn, args, timeout: timeout);
    return r is Map<String, Object?> ? r : (r as Map<Object?, Object?>?)?.cast<String, Object?>();
  }

  // ── 网络自检门（插件自己检查到目标站点的连通性）──────────────────

  /// 调用插件的 `health()` 全局函数（插件契约可选面，docs/PLUGIN.md §3.2）
  /// ——插件探测自己目标站点的网络状态。旧版插件未定义 health() → 视为
  /// 健康（向后兼容，不设门）；探测本身失败 → 不健康。
  Future<bool> _isHealthy() async {
    final now = DateTime.now();
    final until = _blockedUntil;
    if (until != null && now.isBefore(until)) {
      return false;
    }
    if (until != null && !now.isBefore(until)) {
      // 冷却结束：清除旧熔断原因，重新探测
      _blockKind = null;
      _blockReason = null;
      _blockedUntil = null;
    }
    final last = _healthAt;
    if (last != null &&
        now.difference(last) <
            (_healthOk ? const Duration(seconds: 90) : const Duration(seconds: 30))) {
      return _healthOk;
    }
    try {
      final r = await _callMap('health', const [],
          timeout: const Duration(seconds: 6));
      // null / 无 ok 键 = 旧版插件（未实现自检）→ 不设门（向后兼容）；
      // 显式 ok=false = 插件自检到站点不可达 → 不健康。
      _healthOk = r == null || r['ok'] != false;
      if (!_healthOk) {
        _blockKind = PluginBlockKind.networkUnavailable;
        _blockReason = '站点不可达';
        _blockedUntil = now.add(const Duration(seconds: 30));
      }
    } on PluginInvokeException catch (e) {
      if (e.message.contains('未定义全局函数')) {
        _healthOk = true; // 旧版插件无自检函数：不设门
      } else {
        _healthOk = false;
        _blockKind = PluginBlockKind.networkUnavailable;
        _blockReason = '站点不可达';
        _blockedUntil = now.add(const Duration(seconds: 30));
      }
    } on Object {
      _healthOk = false;
      _blockKind = PluginBlockKind.networkUnavailable;
      _blockReason = '站点不可达';
      _blockedUntil = now.add(const Duration(seconds: 30));
    }
    _healthAt = DateTime.now();
    return _healthOk;
  }

  /// 服务门：处于熔断期或站点自检未通过 → 立即短路抛出 [PluginBlockedException]。
  Future<void> _gate() async {
    if (await _isHealthy()) {
      return;
    }
    throw PluginBlockedException(
      pluginId: id,
      pluginName: name,
      kind: _blockKind ?? PluginBlockKind.networkUnavailable,
      reasonLabel: _blockReason ?? '站点不可达',
      detail: _blockKind == null || _blockKind == PluginBlockKind.networkUnavailable
          ? '站点网络自检未通过'
          : '本源已暂停服务',
    );
  }

  Future<T> _guardedCall<T>(Future<T> Function() fn) async {
    await _gate();
    try {
      return await fn();
    } on PluginBlockedException {
      rethrow;
    } on Object catch (e) {
      final kind = _classifyFailure(e);
      if (kind != null) {
        final reason = switch (kind) {
          PluginBlockKind.rateLimited => '访问频率受限',
          PluginBlockKind.verificationFailed => '校验失败',
          PluginBlockKind.authExpired => '登录已失效',
          PluginBlockKind.networkUnavailable => '站点不可达',
        };
        _trip(kind, reason, const Duration(minutes: 5));
        throw PluginBlockedException(
          pluginId: id,
          pluginName: name,
          kind: kind,
          reasonLabel: reason,
          detail: '$e',
        );
      }
      rethrow;
    }
  }

  /// 公开健康检查口（UI 可用状态显示/搜索就绪预检共用同一缓存）。
  Future<bool> checkHealth() => _isHealthy();

  /// URL 归属判定：插件认领 → 返回其 id；不认领/失败 → null。
  @override
  Future<String?> match(String url) => _guardedCall(() async {
        final r =
            await _callMap('match', [url], timeout: const Duration(seconds: 12));
        final id = r?['id'];
        return id is String && id.isNotEmpty ? id : null;
      });

  /// 元数据 + 全部子曲目（docs/PLUGIN.md §3.2）。
  @override
  Future<Map<String, Object?>?> resolve(String url) => _guardedCall(
      () => _callMap('resolve', [url], timeout: const Duration(seconds: 25)));

  /// 音频直链 + 下载所需请求头。
  @override
  Future<Map<String, Object?>?> stream(String trackId) => _guardedCall(
      () => _callMap('stream', [trackId], timeout: const Duration(seconds: 25)));

  /// 歌词（{ synced?, plain? }）或 null。
  @override
  Future<Map<String, Object?>?> lyrics(String trackId) => _guardedCall(
      () => _callMap('lyrics', [trackId], timeout: const Duration(seconds: 20)));

  /// 站内搜索（docs/PLUGIN.md §3.2）。关键词由调用方按每源配置组装
  /// 前缀/后缀（见 [SourcePlugins.queryFor]），这里原样透传。
  @override
  Future<List<Map<String, Object?>>> search(String q) => _guardedCall(() async {
        final r = await _callMap('search', [q],
            timeout: const Duration(seconds: 20));
        final items = r?['items'];
        if (items is! List) {
          return const [];
        }
        return items
            .whereType<Map>()
            .map((m) => m.cast<String, Object?>())
            .toList(growable: false);
      });

  @override
  Future<String?> authKind() async {
    final r = await _callMap('authKind', const [], timeout: const Duration(seconds: 8));
    return r?['kind'] as String?;
  }

  @override
  Future<Map<String, Object?>?> authStart() =>
      _callMap('authStart', const [], timeout: const Duration(seconds: 15));

  @override
  Future<Map<String, Object?>?> authPoll() =>
      _callMap('authPoll', const [], timeout: const Duration(seconds: 15));

  @override
  Future<Map<String, Object?>?> authImport(String header) =>
      _callMap('authImport', [header], timeout: const Duration(seconds: 8));

  @override
  Future<({bool loggedIn, String account})> authStatus() async {
    final r = await _callMap('authStatus', const [], timeout: const Duration(seconds: 8));
    return (
      loggedIn: r?['loggedIn'] == true,
      account: (r?['account'] as String?) ?? '',
    );
  }

  @override
  Future<void> authLogout() async {
    await _call('authLogout', const [], timeout: const Duration(seconds: 8));
  }

  void dispose() {
    final f = _sessionFuture;
    if (f != null) {
      unawaited(f.then((s) => s.dispose()).catchError((Object _) {}));
    }
    _sessionFuture = null;
  }
}

/// 已启用音频源插件的枚举与路由（含内置直链源 [direct]）。
class SourcePlugins {
  SourcePlugins(this._registry, this._runtime,
      {this.onMatchError,
      this.onAvailabilityChanged,
      DirectSourcePlugin? direct,
      this.affixOf})
      : direct = direct ?? DirectSourcePlugin();

  final PluginRegistry _registry;
  final PluginRuntimePort _runtime;
  void Function()? onAvailabilityChanged;

  /// 每源搜索词前缀/后缀查询（用户配置优先，缺省用内置默认——
  /// 如 B站默认「分p」后缀）。null = 无配置，原词透传。
  final Future<(String prefix, String suffix)> Function(String pluginId)?
      affixOf;

  /// 组装发往某源的关键词：用户原词 + 该源配置的前/后缀。前/后缀只在
  /// 出站关键词生效——输入框与结果列表仍显示用户原词。
  Future<String> queryFor(SourceContract source, String q) async {
    final affixOf = this.affixOf;
    if (affixOf == null) {
      return q;
    }
    final (prefix, suffix) = await affixOf(source.id);
    return '$prefix$q$suffix';
  }

  /// 内置直链源：裸音频直链的认领/解析/透传（不进插件中心、不参聚合搜索）。
  final DirectSourcePlugin direct;

  /// 插件 match() 抛错回调（插件崩/会话打不开/超时）——路由失败不再伪装成
  /// 「无人认领」：state 层接诊断/日志追踪。
  final void Function(String pluginId, Object error, StackTrace? st)?
      onMatchError;

  final List<SourcePluginHandle> _handles = [];

  /// 枚举已启用且带 source 能力的插件。**每次调用都与注册表对账**——
  /// 旧实现把句柄缓存到实例上，插件禁用/卸载后仍留在缓存里继续被使用
  /// （关闭启用仍会被使用的根因）。对账规则：仍在启用名单且版本未变的
  /// 复用既有句柄（保住沙箱会话），禁用/卸载的收掉会话，新装/更新的
  /// 开新句柄。
  Future<List<SourcePluginHandle>> enabled() async {
    final all = await _registry.list();
    final wanted = [
      for (final p in all)
        if (p.enabled && p.manifest.activeCapabilities.contains('source')) p,
    ];
    final old = List.of(_handles);
    final kept = <SourcePluginHandle>[];
    for (final p in wanted) {
      // 仍在启用名单且版本未变 → 复用既有句柄（保住沙箱会话）；更新
      // 安装（version/sha 变化）或新装 → 开新句柄。顺序跟随注册表。
      SourcePluginHandle? reuse;
      for (final h in old) {
        if (h.id == p.manifest.id &&
            h.plugin.sha256 == p.sha256 &&
            !kept.contains(h)) {
          reuse = h;
          break;
        }
      }
      kept.add(reuse ??
          SourcePluginHandle(_runtime, p,
              onAvailabilityChanged: () => onAvailabilityChanged?.call()));
    }
    // 不在名单的旧句柄收掉会话（禁用/卸载/换版）
    for (final h in old) {
      if (!kept.contains(h)) {
        h.dispose();
      }
    }
    _handles
      ..clear()
      ..addAll(kept);
    return List.unmodifiable(_handles);
  }

  /// 插件安装/启停/卸载后调用：下一次枚举重扫注册表。
  void reset() {
    for (final h in _handles) {
      h.dispose();
    }
    _handles.clear();
  }

  Future<SourceContract?> byId(String id) async {
    for (final h in await enabled()) {
      if (h.id == id) {
        return h;
      }
    }
    return id == direct.id ? direct : null;
  }

  /// URL → 插件 id 路由：先问已启用外挂插件，再问内置直链源；
  /// 都不认领 → null（调用方提示无法识别）。
  Future<String?> routeUrl(String url) async {
    for (final h in await enabled()) {
      try {
        if (await h.match(url) != null) {
          return h.id;
        }
      } on Object catch (e, st) {
        // 单插件路由失败不影响其余插件——但必须有痕迹（经回调记录）
        onMatchError?.call(h.id, e, st);
      }
    }
    try {
      if (await direct.match(url) != null) {
        return direct.id;
      }
    } on Object catch (e, st) {
      onMatchError?.call(direct.id, e, st);
    }
    return null;
  }

  // ── 聚合搜索：所有插件并行工作，谁先回复谁先上屏 ───────────────────

  /// 聚合站内搜索：**所有已启用插件一起工作**，全部并行发出，谁先回复
  /// 谁的事件先到——UI 收到即上屏，不等最慢的插件。全部插件返回后流
  /// 关闭；订阅取消（用户离开搜索页）即放弃尚未返回的部分。单插件报错
  /// 不打断其余插件，也不上抛——错误随该插件的事件带回，由调用方记日志。
  /// [only] = 显式参与者名单（页面按 开启+健康+登录态 预筛后传入）；
  /// 缺省 = 全部已启用外挂插件。
  Stream<SourceSearchReply> searchAll(String q, {List<SourceContract>? only}) {
    late final StreamController<SourceSearchReply> ctrl;
    ctrl = StreamController<SourceSearchReply>(
      onListen: () => unawaited(_fanoutSearch(ctrl, q, only)),
    );
    return ctrl.stream;
  }

  /// 扇出：逐插件并行发起搜索，回复即推入 [ctrl]；全部返回后关流。
  Future<void> _fanoutSearch(
      StreamController<SourceSearchReply> ctrl, String q,
      List<SourceContract>? only) async {
    final handles = only ?? await enabled();
    if (ctrl.isClosed) {
      return;
    }
    if (handles.isEmpty) {
      await ctrl.close();
      return;
    }
    var pending = handles.length;
    Future<void> one(SourceContract h) async {
      Object? error;
      var items = const <Map<String, Object?>>[];
      try {
        // 出站关键词按每源前/后缀配置组装；插件报错随事件带回
        // （调用方记日志），不打断其余插件。
        items = await h.search(await queryFor(h, q));
      } on Object catch (e) {
        error = e;
      }
      if (!ctrl.isClosed) {
        ctrl.add(SourceSearchReply(h.id, h.name, items, error));
      }
      pending--;
      if (pending == 0 && !ctrl.isClosed) {
        await ctrl.close();
      }
    }

    for (final h in handles) {
      unawaited(one(h));
    }
  }
}
