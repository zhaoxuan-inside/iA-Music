/// 插件化封面抓取适配器（CoverFetchPort）：
/// 枚举所有已启用且声明 `cover` 能力的 `.plugin.js` 插件，按顺序尝试
/// `fetchCover({title, artist, album})` 获取封面 URL 并下载字节。
library;

import 'dart:async';
import 'dart:io';

import '../../abstract/contracts/cover_port.dart';
import '../../abstract/plugin_core/plugin_registry.dart';
import '../../abstract/plugin_core/plugin_runtime.dart';

class PluginCoverFetchAdapter implements CoverFetchPort {
  PluginCoverFetchAdapter({
    required this.registry,
    required this.runtime,
    this.onPluginError,
  });

  final PluginRegistry registry;
  final PluginRuntimePort runtime;
  final void Function(String pluginId, Object error, [StackTrace? st])?
      onPluginError;

  final Map<String, Future<PluginSession>> _sessions = {};
  final Map<String, (DateTime at, bool ok)> _health = {};
  HttpClient? _client;
  bool _closed = false;

  static const int _maxImageBytes = 4 * 1024 * 1024;
  static const String _ua = 'iA-Music/2.0 (https://github.com/HardStone/iA-Music)';

  HttpClient get _http =>
      _client ??= HttpClient()..connectionTimeout = const Duration(seconds: 10);

  Future<PluginSession> _sessionFor(InstalledPlugin plugin) {
    return _sessions[plugin.manifest.id] ??=
        runtime.open(plugin).catchError((Object e) {
          _sessions.remove(plugin.manifest.id);
          throw e;
        });
  }

  Future<bool> _isHealthy(InstalledPlugin plugin) async {
    final id = plugin.manifest.id;
    final cached = _health[id];
    final now = DateTime.now();
    if (cached != null &&
        now.difference(cached.$1) <
            (cached.$2
                ? const Duration(seconds: 90)
                : const Duration(seconds: 30))) {
      return cached.$2;
    }
    var ok = true;
    try {
      final session = await _sessionFor(plugin);
      final res =
          await session.call('health', const [], timeout: const Duration(seconds: 6));
      if (res is bool) ok = res;
    } on Object {
      // 未定义 health() 或探测失败：若插件没有 health 函数则视为可用，其余记不健康
      ok = false;
    }
    _health[id] = (now, ok);
    return ok;
  }

  @override
  Future<CoverResult?> fetch(CoverQuery query) async {
    if (_closed) return null;
    final title = query.title.trim();
    if (title.isEmpty) return null;
    final plugins = await registry.list();
    final coverPlugins = [
      for (final p in plugins)
        if (p.enabled && p.manifest.activeCapabilities.contains('cover')) p,
    ];
    for (final p in coverPlugins) {
      if (!await _isHealthy(p)) continue;
      try {
        final session = await _sessionFor(p);
        final res = await session.call(
          'fetchCover',
          [
            {
              'title': title,
              'artist': query.artist.trim(),
              if (query.album != null) 'album': query.album,
            }
          ],
          timeout: const Duration(seconds: 15),
        );
        if (res is! Map) continue;
        final rawUrl = '${res['url'] ?? ''}'.trim();
        if (rawUrl.isEmpty) continue;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null) continue;
        final safeUri =
            uri.scheme == 'http' ? uri.replace(scheme: 'https') : uri;
        final headers = (res['headers'] as Map?)?.cast<String, Object?>();
        final bytes = await _getBytes(safeUri, headers: headers);
        if (bytes != null) {
          return CoverResult(bytes: bytes.$1, contentType: bytes.$2);
        }
      } on Object catch (e, st) {
        onPluginError?.call(p.manifest.id, e, st);
      }
    }
    return null;
  }

  Future<(List<int>, String)?> _getBytes(Uri uri,
      {Map<String, Object?>? headers}) async {
    final req = await _http.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    headers?.forEach((k, v) {
      if (v != null) req.headers.set(k, '$v');
    });
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await res.drain<void>();
      return null;
    }
    final out = <int>[];
    await for (final chunk in res) {
      if (out.length + chunk.length > _maxImageBytes) {
        return null;
      }
      out.addAll(chunk);
    }
    if (out.isEmpty) return null;
    final ct = res.headers.contentType?.mimeType ?? 'image/jpeg';
    return (out, ct);
  }

  void dispose() {
    _closed = true;
    _client?.close(force: true);
    _client = null;
  }
}
