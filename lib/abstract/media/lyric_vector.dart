/// 歌词向量引擎：词域哈希嵌入（宿主 Dart 纯函数，零模型下载）。
///
/// 原理：LRC 抽词（CJK 单字+二字组 / 拉丁词小写）→ FNV-1a 稳定哈希分桶
/// → sublinear tf 加权 → 256 维 L2 归一化。相似度 = 余弦：
/// * 同词域/同主题词共现 → 相近（同唱一件事、同一种用词）；
/// * **非深层语义**（同义词、比喻不识别）——语义级相似需要文本嵌入模型，
///   属未来批次（涉及原生侧推理）。
/// 确定性保证：FNV-1a 跨进程/跨重启稳定（Dart String.hashCode 会随机化，
/// 不可用）——同一歌词全文重算恒得同向量。
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../app/config/embedding_config.dart';

/// FNV-1a 32 位（逐字节；跨进程稳定——分桶的唯一随机源）。
int _fnv1a(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h ^= b;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// LRC 抽词：剥时间轴/元数据标签后，
/// * CJK：逐字 + 相邻二字组（中文无分词也有足够主题信号）；
/// * 拉丁/数字：连续 [a-z0-9]+ 词（小写）。
List<String> lyricTokens(String lrc) {
  final body = lrc
      .split('\n')
      .map((line) => line
          .replaceAll(RegExp(r'^\s*\[(?:[^\]]*)\]\s*'), '') // 时间轴/标签
          .trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
  final tokens = <String>[];
  final buffer = StringBuffer();
  void flushWord() {
    final w = buffer.toString().toLowerCase();
    if (w.length >= 2) {
      tokens.add(w);
    }
    buffer.clear();
  }

  final units = body.runes.toList();
  String? prevCjk;
  for (final r in units) {
    final ch = String.fromCharCode(r);
    if (RegExp(r'[\u3400-\u9FFF\uF900-\uFAFF]').hasMatch(ch)) {
      flushWord();
      tokens.add(ch);
      if (prevCjk != null) {
        tokens.add('$prevCjk$ch'); // 二字组：词与短语的最小主题单元
      }
      prevCjk = ch;
    } else if (RegExp(r'[a-zA-Z0-9]').hasMatch(ch)) {
      prevCjk = null;
      buffer.write(ch);
    } else {
      flushWord();
      prevCjk = null;
    }
  }
  flushWord();
  return tokens;
}

/// 歌词全文 → 256 维 L2 归一化向量（sublinear tf：1+ln(词频)）。
Float32List lyricEmbedding(String lrc) {
  final dim = kLyricEmbeddingDim;
  final vec = Float32List(dim);
  final counts = <String, int>{};
  for (final t in lyricTokens(lrc)) {
    counts[t] = (counts[t] ?? 0) + 1;
  }
  counts.forEach((token, count) {
    final bucket = _fnv1a(token) % dim;
    vec[bucket] += 1 + math.log(count.toDouble());
  });
  var norm = 0.0;
  for (final v in vec) {
    norm += v * v;
  }
  if (norm > 0) {
    final inv = 1 / math.sqrt(norm);
    for (var i = 0; i < dim; i++) {
      vec[i] *= inv;
    }
  }
  return vec;
}
