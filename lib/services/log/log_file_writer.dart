/// 追踪日志文件写入器：追加到单个 `<logsDir>/trace.log`（100MB 循环使用）。
///
/// 滚动策略：
/// * 单文件上限 [maxBytes]（默认 100MB），只保留单个 `trace.log`；
/// * 达到上限时保留文件末尾最新一半字节（对齐到换行符边界），截断重写后
///   继续追加——磁盘占用恒定不超过 [maxBytes]；
/// * 写入串行化（链式 Future）保证多来源并发时行序不乱；
/// * 读写失败一律静默——日志系统自身绝不阻断主流程。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class LogFileWriter {
  LogFileWriter({required this.dir, this.maxBytes = 100 * 1024 * 1024});

  /// 日志目录（CacheDirs.logs）。
  final String dir;

  /// 单文件上限（循环阈值），默认 100MB，测试可注入小值。
  final int maxBytes;

  Future<void>? _pending;

  File get _current => File('$dir${Platform.pathSeparator}trace.log');

  String get currentPath => _current.path;

  /// 追加一段日志文本（串行化保序）。
  Future<void> writeLine(String line) {
    _pending = _pending?.then((_) => _write(line)) ?? _write(line);
    return _pending!;
  }

  /// 清空磁盘日志文件。
  Future<void> clear() {
    _pending = _pending?.then((_) => _clear()) ?? _clear();
    return _pending!;
  }

  Future<void> _clear() async {
    try {
      final f = _current;
      if (await f.exists()) {
        await f.delete();
      }
    } on Object {
      // 静默
    }
  }

  Future<void> _write(String line) async {
    try {
      await Directory(dir).create(recursive: true);
      final f = _current;
      var payload = utf8.encode('$line\n');
      if (payload.length > maxBytes) {
        payload = payload.sublist(payload.length - maxBytes);
      }
      if (await f.exists()) {
        final existingLen = await f.length();
        if (existingLen + payload.length > maxBytes) {
          final bytes = await f.readAsBytes();
          final budget = (maxBytes - payload.length).clamp(0, maxBytes);
          final targetKeep = (budget ~/ 2).clamp(0, bytes.length);
          var start = bytes.length - targetKeep;
          // 对齐到完整行起点，避免截断半行字符
          while (start < bytes.length && bytes[start] != 0x0A) {
            start++;
          }
          if (start < bytes.length && bytes[start] == 0x0A) {
            start++;
          }
          final kept =
              start < bytes.length ? bytes.sublist(start) : const <int>[];
          final merged = <int>[...kept, ...payload];
          await f.writeAsBytes(merged, mode: FileMode.write, flush: false);
          return;
        }
      }
      await f.writeAsBytes(payload, mode: FileMode.append, flush: false);
    } on Object {
      // 日志写入失败静默：不影响被记录的业务流程
    }
  }
}
