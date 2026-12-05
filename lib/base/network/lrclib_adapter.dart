/// LyricTextSearchPort 实现——lrclib.net 免 key API。
///
/// 链路（v1 实证）：/api/get（全参数）→ /api/search(artist+track) →
/// /api/search(q) → /api/search(仅 track_name)。候选接受两级：±2s 严格窗
/// （版本正确性优先）→ 全超窗时按 归一化 歌名+歌手 精确/互含 匹配兜底，
/// 取时长差最小者（零额外网络）。传输异常重试一次；非 200 是真语义
/// （未命中/拒绝）不吞。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../abstract/models/errors.dart';
import '../../abstract/contracts/lyrics_port.dart';

class LrclibAdapter implements LyricTextSearchPort {
  LrclibAdapter({HttpClient? client});

  static const String _host = 'lrclib.net';
  static const String _ua = 'iA-Music/2.0 (https://github.com/HardStone/iA-Music)';

  HttpClient? _client;
  bool _closed = false;

  HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);

  Uri _get(String path, Map<String, String> params) => Uri.https(_host, path, params);

  @override
  Future<LyricHit?> getByFields({
    required String title,
    required String artist,
    int? durationMs,
  }) async {
    if (title.isEmpty) {
      return null;
    }
    final got = await _json(_get('/api/get', {
      'track_name': title,
      if (artist.isNotEmpty) 'artist_name': artist,
      if (durationMs != null) 'duration': '${(durationMs / 1000).round()}',
    }));
    if (got != null && _accept(got, durationMs)) {
      return _toHit(got);
    }
    // 二级采纳的候选池：沿途抓到的超窗候选零成本收集（不追加网络）。
    final relaxed = <Map<String, dynamic>>[];
    for (final items in [
      await _searchList(_get('/api/search', {
        if (artist.isNotEmpty) 'artist_name': artist,
        'track_name': title,
      })),
      await _searchList(_get('/api/search', {
        'q': artist.isEmpty ? title : '$artist $title',
      })),
      if (durationMs != null)
        await _searchList(_get('/api/search', {'track_name': title})),
    ]) {
      for (final it in items) {
        if (_accept(it, durationMs)) {
          return _toHit(it);
        }
        if (_looseMatch(it, title, artist)) {
          relaxed.add(it);
        }
      }
    }
    // 兜底：全部候选超时长窗 → 归一化 歌名+歌手 精确（或互含）匹配里选
    // 时长差最小者。实测（2026-11，9 首中英热歌 × 偏移矩阵）：±2s 窗口下
    // 偏 3s 命中率即掉到 56%、+15s 仅 33%，而本地时长偏移（提取裁头尾/
    // Remaster/专辑版）是常态；歌名+歌手同琴匹配下歌词基本同曲，误配伤
    // 害远低于拿不到词。
    if (relaxed.isNotEmpty) {
      Map<String, dynamic> best = relaxed.first;
      var bestGap = _durationGap(best, durationMs);
      for (final c in relaxed.skip(1)) {
        final gap = _durationGap(c, durationMs);
        if (gap < bestGap) {
          best = c;
          bestGap = gap;
        }
      }
      return _toHit(best);
    }
    return null;
  }

  bool _accept(Map<String, dynamic> cand, int? durationMs) {
    final hasLyric =
        ((cand['syncedLyrics'] as String?)?.trim().isNotEmpty ?? false) ||
            ((cand['plainLyrics'] as String?)?.trim().isNotEmpty ?? false);
    if (!hasLyric) {
      return false;
    }
    final dur = (cand['duration'] as num?)?.toInt();
    if (durationMs != null && dur != null) {
      return (dur * 1000 - durationMs).abs() <= 2000;
    }
    return true;
  }

  /// 兜底匹配：歌手归一化相等（有歌手查询时）+ 歌名归一化相等或互含。
  bool _looseMatch(Map<String, dynamic> cand, String title, String artist) {
    final hasLyric =
        ((cand['syncedLyrics'] as String?)?.trim().isNotEmpty ?? false) ||
            ((cand['plainLyrics'] as String?)?.trim().isNotEmpty ?? false);
    if (!hasLyric) {
      return false;
    }
    final tn = _norm((cand['trackName'] as String?) ?? '');
    final qT = _norm(title);
    if (tn.isEmpty || qT.isEmpty) {
      return false;
    }
    if (artist.trim().isNotEmpty &&
        _norm((cand['artistName'] as String?) ?? '') != _norm(artist)) {
      return false;
    }
    return tn == qT || tn.contains(qT) || qT.contains(tn);
  }

  int _durationGap(Map<String, dynamic> cand, int? durationMs) {
    final dur = (cand['duration'] as num?)?.toInt();
    if (durationMs == null || dur == null) {
      return 0;
    }
    return (dur * 1000 - durationMs).abs();
  }

  /// 归一化：小写 + 折叠空白（歌名/歌手比对口径）。
  String _norm(String s) =>
      s.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

  @override
  Future<List<LrcMatch>> searchMatches(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      return const <LrcMatch>[];
    }
    final items = await _searchList(_get('/api/search', {'q': q}));
    final ms = <LrcMatch>[];
    for (final it in items) {
      final m = _toMatch(it);
      if (m != null) {
        ms.add(m);
      }
    }
    return ms;
  }

  LrcMatch? _toMatch(Map<String, dynamic> j) {
    final hasLyric =
        ((j['syncedLyrics'] as String?)?.trim().isNotEmpty ?? false) ||
            ((j['plainLyrics'] as String?)?.trim().isNotEmpty ?? false);
    if (!hasLyric) {
      return null;
    }
    final dur = (j['duration'] as num?)?.toInt() ?? 0;
    return LrcMatch(
      trackName: (j['trackName'] as String?)?.trim() ?? '',
      artistName: (j['artistName'] as String?)?.trim() ?? '',
      durationMs: dur * 1000,
      syncedLrc: (j['syncedLyrics'] as String?) ?? '',
      plainLrc: (j['plainLyrics'] as String?) ?? '',
    );
  }

  LyricHit? _toHit(Map<String, dynamic> j) {
    final synced = (j['syncedLyrics'] as String?) ?? '';
    final plain = (j['plainLyrics'] as String?) ?? '';
    if (synced.trim().isEmpty && plain.trim().isEmpty) {
      return null;
    }
    return LyricHit(syncedLrc: synced, plainLrc: plain);
  }

  Future<Map<String, dynamic>?> _json(Uri uri) async {
    final body = await _fetchBody(uri);
    if (body == null || body.code != 200) {
      return null;
    }
    try {
      return jsonDecode(body.body) as Map<String, dynamic>;
    } on Object {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> _searchList(Uri uri) async {
    final body = await _fetchBody(uri);
    if (body == null || body.code != 200) {
      return const <Map<String, dynamic>>[];
    }
    try {
      final list = jsonDecode(body.body) as List<dynamic>;
      return [for (final it in list) it as Map<String, dynamic>];
    } on Object {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<({int code, String body})?> _fetchBody(Uri uri, {int attempt = 0}) async {
    if (_closed) {
      return null;
    }
    try {
      final rq = await _http.getUrl(uri)
        ..headers.set(HttpHeaders.userAgentHeader, _ua);
      final rs = await rq.close();
      final code = rs.statusCode;
      final body = await rs.transform(utf8.decoder).join();
      return (code: code, body: body);
    } on Exception {
      if (attempt == 0) {
        return _fetchBody(uri, attempt: 1); // TLS/连接抖动重试一次
      }
      throw NetworkError(detail: 'lrclib $uri 不可达');
    }
  }

  Future<void> dispose() async {
    _closed = true;
    _client?.close();
    _client = null;
  }
}
