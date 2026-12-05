/// 内置插件 · 指纹识别（builtin.recognize）：歌名/歌手/专辑/音轨四阶段的
/// 识别产物源——chromaprint 指纹（原生桥）→ AcoustID 最佳录音。
///
/// 识别链产出四个阶段共用的同一结论（架构纪律：一条识别链，拆开调度
/// 只会重复网络往返）。key 无效等配置级致命 → 会话内禁用（重启自愈）。
library;

import 'dart:io';

import '../../app/config/acoustid_config.dart';
import '../../abstract/models/track.dart';
import '../../abstract/models/errors.dart';
import '../../abstract/contracts/fingerprint_port.dart';
import '../../abstract/network/acoustid_gateway.dart';
import 'built_in_plugin.dart';

class RecognizePlugin extends BuiltInPlugin {
  RecognizePlugin({this.fingerprintPort, this.acoustid, super.probeHook})
      : super(
          id: 'builtin.recognize',
          name: '指纹识别',
          capabilities: const ['metadata'],
        );

  /// 指纹桥（null = 本环境无指纹能力，直接回退文字链）。
  final FingerprintPort? fingerprintPort;
  final AcoustidClient? acoustid;

  /// key 无效等配置级致命：本会话内禁用指纹链（后续曲目直走文字链）。
  bool disabled = false;

  @override
  Future<bool> runProbe() async {
    // AcoustID 服务探活（任意状态码都算可达；连接级失败才算不健康）。
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final host = Uri.parse(kAcoustidLookupUrl).host;
      final req = await client.headUrl(Uri.https(host));
      final res = await req.close();
      await res.drain<void>();
      return true;
    } on Object {
      return false;
    } finally {
      client.close();
    }
  }

  /// 识别一首：指纹 → AcoustID 最佳录音。失败/无匹配/禁用 → null
  /// （回退文字链），不抛网络错——识别是可选加速级，不该炸掉整曲。
  /// [AuthError]（key 无效）= 配置级致命 → 禁用本会话指纹链。
  Future<AcoustidMatch?> identify(
    Track t, {
    void Function(String source, Object error)? onSoftError,
  }) async {
    final fpPort = fingerprintPort;
    final client = acoustid;
    if (disabled || fpPort == null || client == null || t.durationMs <= 0) {
      return null;
    }
    if (!await health()) {
      return null; // 服务自检未通过：本曲回退文字链，不硬试
    }
    try {
      final fp = await fpPort.fingerprint(t.path, durationMs: t.durationMs);      if (fp == null) {
        return null;
      }
      return await client.lookup(
          fingerprint: fp.fingerprint, durationMs: fp.durationMs);
    } on AuthError catch (e) {
      disabled = true;
      onSoftError?.call('指纹识别禁用（key 无效） · ${t.title}', e);
      return null;
    } on Object catch (e) {
      onSoftError?.call('指纹识别 · ${t.title}', e);
      return null;
    }
  }
}
