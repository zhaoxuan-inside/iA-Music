/// 内置域插件容器：补全管道对五个内置插件的唯一依赖面。
///
/// 8 个处理磁贴 ← 5 个内置插件（识别链一条产出 歌名/歌手/专辑/音轨 四阶段）：
/// direct（提取）/ recognize（识别）/ lrclib（歌词）/ cover（封面）/ yamnet（向量）。
/// [defaults] 供旧装配/测试使用：包住原始端口、探针恒健康（确定性不碰网络）；
/// 生产装配经组合根注入带真实自检的插件。
library;

import '../../abstract/contracts/embedding_port.dart';
import '../../abstract/contracts/fingerprint_port.dart';
import '../../abstract/contracts/lyrics_port.dart';
import '../../abstract/network/acoustid_gateway.dart';
import '../../abstract/media/cover_chain.dart';
import 'built_in_plugin.dart';
import 'cover_plugin.dart';
import 'lrclib_plugin.dart';
import 'recognize_plugin.dart';
import 'yamnet_plugin.dart';

class DomainPlugins {
  DomainPlugins({
    required this.recognize,
    required this.lrclib,
    required this.cover,
    required this.yamnet,
  });

  final RecognizePlugin recognize;
  final LrclibPlugin lrclib;
  final CoverPlugin cover;
  final YamnetPlugin yamnet;

  /// 全量内置插件清单（诊断/测试面）。
  List<BuiltInPlugin> get all =>
      [recognize, lrclib, cover, yamnet];

  /// 旧口径兜底装配：包住原始端口，探针恒健康（不碰网络，确定性）。
  factory DomainPlugins.defaults({
    FingerprintPort? fingerprintPort,
    AcoustidClient? acoustid,
    LyricTextSearchPort? lyrics,
    CoverChain? coverChain,
    EmbeddingPort? embeddingPort,
    Future<String?> Function()? resolveModel,
  }) {
    Future<bool> healthy() async => true;
    return DomainPlugins(
      recognize: RecognizePlugin(
          fingerprintPort: fingerprintPort,
          acoustid: acoustid,
          probeHook: healthy),
      lrclib: LrclibPlugin(port: lyrics ?? _NullLyrics(), probeHook: healthy),
      cover: CoverPlugin(chain: coverChain, probeHook: healthy),
      yamnet: YamnetPlugin(
          port: embeddingPort, resolveModel: resolveModel, probeHook: healthy),
    );
  }
}

/// 空歌词端口（defaults 无词面：查即空，不碰网络）。
class _NullLyrics implements LyricTextSearchPort {
  @override
  Future<LyricHit?> getByFields(
          {required String title,
          required String artist,
          int? durationMs}) async =>
      null;
  @override
  Future<List<LrcMatch>> searchMatches(String query) async => const [];
}
