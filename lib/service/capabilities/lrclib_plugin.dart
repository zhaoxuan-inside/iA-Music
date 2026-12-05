/// 内置插件 · 歌词（builtin.lrclib）：歌词阶段的产物源 + 文字链识别底座
/// （LRCLIB 免 key API；识别/歌词共用同一候选池，零额外网络）。
library;

import 'dart:io';

import '../../abstract/contracts/lyrics_port.dart';
import 'built_in_plugin.dart';

class LrclibPlugin extends BuiltInPlugin {
  LrclibPlugin({required this.port, super.probeHook})
      : super(
          id: 'builtin.lrclib',
          name: '歌词库',
          capabilities: const ['lyrics', 'metadata'],
        );

  /// LRCLIB 适配器（domain 端口；组合根注入实例）。
  final LyricTextSearchPort port;

  @override
  Future<bool> runProbe() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.headUrl(Uri.https('lrclib.net'));
      final res = await req.close();
      await res.drain<void>();
      return true;
    } on Object {
      return false;
    } finally {
      client.close();
    }
  }

  /// 文字链候选搜索（歌词阶段的底座）。 unhealthy → 空候选（批次级
  /// gate 在服务层先行短路，这里兜底不炸）。
  Future<List<LrcMatch>> searchMatches(String query) async =>
      await health() ? port.searchMatches(query) : const <LrcMatch>[];

  /// 定点取词（识别链采纳后的歌词补齐）。
  Future<LyricHit?> getByFields({
    required String title,
    required String artist,
    int? durationMs,
  }) async =>
      await health()
          ? port.getByFields(
              title: title, artist: artist, durationMs: durationMs)
          : null;
}
