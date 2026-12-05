/// 日志文件写入器测试——追加保序、单个 ≤100MB 文件循环使用。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/base/storage/log_file_writer.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('log_writer_test');
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  test('追加保序：多来源并发写入按提交顺序落盘', () async {
    final w = LogFileWriter(dir: dir.path);
    await Future.wait([
      w.writeLine('one'),
      w.writeLine('two'),
      w.writeLine('three'),
    ]);
    final content = await File(
            '${dir.path}${Platform.pathSeparator}trace.log')
        .readAsString();
    expect(content, 'one\ntwo\nthree\n');
  });

  test('单文件循环：超过上限不生成备份文件，截断旧行保留最新内容且总字节 ≤ maxBytes',
      () async {
    final w = LogFileWriter(dir: dir.path, maxBytes: 24);
    await w.writeLine('AAAA'); // 5B
    await w.writeLine('BBBB'); // 10B
    await w.writeLine('CCCC'); // 15B
    await w.writeLine('DDDD'); // 20B
    await w.writeLine('EEEE'); // 25B > 24 → 触发单文件循环
    await w.writeLine('FFFF');

    final current = File('${dir.path}${Platform.pathSeparator}trace.log');
    final backup = File('${dir.path}${Platform.pathSeparator}trace.1.log');
    final content = await current.readAsString();

    expect(await backup.exists(), isFalse, reason: '只使用单个循环文件');
    expect(await current.length(), lessThanOrEqualTo(24));
    expect(content, contains('FFFF'), reason: '保留最新写入');
    expect(content, isNot(contains('AAAA')), reason: '最旧日志已被循环覆盖');
  });
}
