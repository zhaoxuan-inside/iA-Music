/// 内置插件 · 直链音频提取（builtin.direct）：宿主直链通道的插件化。
///
/// 以前散在 CollectRunner/CollectTasksApi 里的「裸音频直链启发式」收拢为
/// 一个真正的 source 契约插件（match/resolve/stream），与外挂音频源插件
/// 同一管道工作——提取 = 插件管线，直链只是其中一个内置源。
/// 健康自检按目标主机分桶（HEAD 探活，通过 90s / 未通过 30s）。
library;

import 'dart:io';

import '../collect/source_contract.dart';
import 'built_in_plugin.dart';

class DirectSourcePlugin extends BuiltInPlugin implements SourceContract {
  DirectSourcePlugin({super.probeHook})
      : super(
          id: 'direct',
          name: '直链音频',
          capabilities: const ['source'],
        );

  static final RegExp _audioRe = RegExp(
      r'\.(mp3|m4a|flac|wav|ogg|opus|aac)(\?|$)',
      caseSensitive: false);

  /// 每主机健康缓存（直链目标任意——按 host 分桶，与总门同 TTL 纪律）。
  final Map<String, (DateTime, bool)> _hostHealth = {};
  final Map<String, int> _hostProbeCounts = {};

  /// 每主机探测次数（测试面：验证未通过结果缓存 30s 不重探）。
  int hostProbes(String url) {
    final uri = Uri.tryParse(url);
    final key =
        '${uri?.host}:${uri!.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80)}';
    return _hostProbeCounts[key] ?? 0;
  }

  /// URL 归属：裸音频直链即认领（与原宿主启发式同口径）。
  @override
  String get id => 'direct';

  @override
  String get name => '直链音频';

  @override
  Future<String?> match(String url) async =>
      url.startsWith('http') && _audioRe.hasMatch(url.toLowerCase())
          ? id
          : null;

  /// 元数据：单曲目，id = URL 本体（stream 原样透传）。目标主机不健康
  /// → 快速失败不提供服务。
  @override
  Future<Map<String, Object?>?> resolve(String url) async {
    await gateFor(url);
    return {
      'title': _baseName(url),
      'artist': '',
      'tracks': [
        {'id': url, 'title': _baseName(url), 'artist': ''},
      ],
    };
  }

  /// 音频直链 + 请求头：直链插件无事可做，原样透传。目标主机不健康
  /// → 快速失败不提供服务（trackId = 直链 URL）。
  @override
  Future<Map<String, Object?>?> stream(String trackId) async {
    await gateFor(trackId);
    return {
      'url': trackId,
      'ext': _extOf(trackId),
      'headers': <String, String>{},
    };
  }

  /// 歌词：直链无源。
  @override
  Future<Map<String, Object?>?> lyrics(String trackId) async => null;

  /// 站内搜索：直链无站点可搜（聚合搜索跳过本源）。
  @override
  Future<List<Map<String, Object?>>> search(String q) async => const [];

  @override
  Future<String?> authKind() async => 'none';
  @override
  Future<Map<String, Object?>?> authStart() async => const {};
  @override
  Future<Map<String, Object?>?> authPoll() async =>
      {'state': 'error', 'message': '无需登录'};
  @override
  Future<Map<String, Object?>?> authImport(String header) async =>
      {'ok': false, 'message': '无需登录'};
  @override
  Future<({bool loggedIn, String account})> authStatus() async =>
      (loggedIn: false, account: '');
  @override
  Future<void> authLogout() async {}

  /// 服务门（带目标）：目标服务最近探测不健康 → 快速失败不提供服务。
  /// 缓存按 host:port 分桶（同主机不同端口 = 不同服务）。
  Future<void> gateFor(String url) async {
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? '';
    if (host.isEmpty) {
      return;
    }
    final key = '$host:${uri!.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80)}';
    final now = DateTime.now();
    final cached = _hostHealth[key];
    if (cached != null) {
      final (at, ok) = cached;
      if (now.difference(at) < (ok ? const Duration(seconds: 90) : const Duration(seconds: 30))) {
        if (!ok) {
          throw PluginGateException(name, '目标主机自检未通过：$key 暂停服务');
        }
        return;
      }
    }
    var ok = true;
    try {
      ok = await _probeHost(url);
    } on Object {
      ok = false;
    }
    _hostProbeCounts[key] = (_hostProbeCounts[key] ?? 0) + 1;
    _hostHealth[key] = (DateTime.now(), ok);
    if (!ok) {
      throw PluginGateException(name, '目标主机自检未通过：$key 暂停服务');
    }
  }

  /// 主机探活：HEAD（部分站点拒 HEAD → 任意状态码都算「可达」，只把
  /// 连接级失败当作不健康——判「网络不健康」，不判内容真假）。
  Future<bool> _probeHost(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.headUrl(Uri.parse(url));
      final res = await req.close();
      await res.drain<void>();
      return true;
    } on Object {
      return false;
    } finally {
      client.close();
    }
  }

  String _baseName(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final name = path.substring(path.lastIndexOf('/') + 1);
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : (name.isEmpty ? 'audio' : name);
  }

  String _extOf(String url) {
    if (url.contains('.') && url.lastIndexOf('.') > url.lastIndexOf('/')) {
      return url.substring(url.lastIndexOf('.') + 1).split('?').first.toLowerCase();
    }
    return 'audio';
  }
}
