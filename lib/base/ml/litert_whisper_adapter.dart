/// Whisper TFLite 本地语音识别适配器（MethodChannel `ia_music/asr`）。
library;

import 'package:flutter/services.dart';

import '../../abstract/contracts/asr_port.dart';
import '../../app/config/asr_config.dart';

class LitertWhisperAdapter implements AsrPort {
  const LitertWhisperAdapter({
    required Future<String?> Function() resolveModel,
    required Future<String?> Function() resolveVocab,
    void Function(String reason)? onUnavailable,
  })  : _resolveModel = resolveModel,
        _resolveVocab = resolveVocab,
        _onUnavailable = onUnavailable;

  final Future<String?> Function() _resolveModel;
  final Future<String?> Function() _resolveVocab;
  final void Function(String reason)? _onUnavailable;

  static const MethodChannel _channel = MethodChannel('ia_music/asr');

  @override
  Future<String?> transcribeToLrc(String path, {required int durationMs}) async {
    final modelPath = await _resolveModel();
    final vocabPath = await _resolveVocab();
    if (modelPath == null || vocabPath == null) {
      _onUnavailable?.call('语音识别模型或词表未就绪');
      return null;
    }
    final maxSec = durationMs > 0
        ? (durationMs / 1000).ceil().clamp(1, kAsrMaxSeconds)
        : kAsrMaxSeconds;
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('transcribe', {
        'path': path,
        'modelPath': modelPath,
        'vocabPath': vocabPath,
        'maxSeconds': maxSec,
      });
      if (raw == null || raw.isEmpty) {
        return null;
      }
      final lines = <String>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final text = ('${item['text'] ?? ''}').trim();
        if (text.isEmpty) continue;
        final startMs = (item['startMs'] as num?)?.toInt() ?? 0;
        lines.add('${_formatTag(startMs)} $text');
      }
      if (lines.isEmpty) return null;
      return lines.join('\n');
    } on MissingPluginException {
      _onUnavailable?.call('原生语音识别通道未注册');
      return null;
    } on PlatformException catch (e) {
      if (e.code == 'model') {
        _onUnavailable?.call('语音识别模型装载失败：${e.message ?? e.code}');
        return null;
      }
      rethrow;
    } on Object catch (e) {
      _onUnavailable?.call('语音识别异常：$e');
      return null;
    }
  }

  static String _formatTag(int ms) {
    final totalCs = (ms / 10).round().clamp(0, 359999);
    final m = totalCs ~/ 6000;
    final s = (totalCs % 6000) ~/ 100;
    final cs = totalCs % 100;
    String two(int n) => n.toString().padLeft(2, '0');
    return '[${two(m)}:${two(s)}.${two(cs)}]';
  }
}
