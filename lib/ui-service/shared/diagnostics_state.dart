/// 诊断记录：任何来源的未捕获/链路异常 → 记录并持久化，常驻「关于」页可读。
///
/// 背景：真机上错误若只走 toast（2.6s 收回）或 debug 控制台，用户来不及读。
/// 这里把错误钉成持久数据（settings KV），关于页常驻展示 + 可复制可清除——
/// 日志展示全 App 只此一处出口（关于页），不散落到各功能页。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';

class DiagEntry {
  const DiagEntry({
    required this.at,
    required this.source,
    required this.detail,
  });

  final DateTime at;
  final String source;
  final String detail;

  Map<String, dynamic> toJson() => {
        'at': at.millisecondsSinceEpoch,
        'source': source,
        'detail': detail,
      };

  static DiagEntry fromJson(Map<String, dynamic> j) => DiagEntry(
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
        source: j['source'] as String? ?? '?',
        detail: j['detail'] as String? ?? '',
      );
}

class DiagnosticsController extends Notifier<DiagEntry?> {
  @override
  DiagEntry? build() {
    // keepAlive：诊断是 app 级单例——auto-dispose 会在无监听者时（后台记录
    // 场景，如补全/提取回调）把 record 中途的 ref 用法炸掉，日志静默丢失。
    ref.keepAlive();
    _load();
    return null;
  }

  static const _key = 'diag.lastError';

  Future<void> _load() async {
    try {
      final raw = await ref.read(settingsServiceProvider).getString(_key);
      if (raw == null || raw.isEmpty) {
        return;
      }
      final j = jsonDecode(raw) as Map<String, dynamic>;
      state = DiagEntry.fromJson(j);
    } on Object {
      // 诊断自身失败不打扰主流程
    }
  }

  /// 记录一条错误（覆盖上一条；同时持久化，跨重启可读）。
  /// 日志追踪开启时同步入册（追踪开关状态由 TraceLogController 自判）。
  Future<void> record(String source, Object error, [StackTrace? st]) async {
    final detail = st == null
        ? '$error'
        : '$error\n${st.toString().split('\n').take(6).join('\n')}';
    final entry = DiagEntry(at: DateTime.now(), source: source, detail: detail);
    state = entry;
    try {
      await ref
          .read(settingsServiceProvider)
          .setString(_key, jsonEncode(entry.toJson()));
    } on Object {
      // 持久化失败不阻断
    }
    unawaited(ref.read(traceLogProvider.notifier).record(source, error, st));
  }

  /// 清除（用户已读/已复制）。
  Future<void> clear() async {
    state = null;
    try {
      await ref.read(settingsServiceProvider).setString(_key, '');
    } on Object {
      // 忽略
    }
  }
}

final diagnosticsProvider =
    NotifierProvider<DiagnosticsController, DiagEntry?>(DiagnosticsController.new);

/// 日志文件持久化开关（默认关；打开后写入单个 100MB 循环文件 trace.log）。
class LogPersistController extends Notifier<bool> {
  static const _key = 'diag.filePersist';

  @override
  bool build() {
    ref.keepAlive();
    _load();
    return false;
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(settingsServiceProvider).getString(_key);
      if (raw == '1') {
        state = true;
      }
    } on Object {
      // 忽略
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      await ref
          .read(settingsServiceProvider)
          .setString(_key, enabled ? '1' : '0');
    } on Object {
      // 忽略
    }
  }
}

final logPersistProvider =
    NotifierProvider<LogPersistController, bool>(LogPersistController.new);

/// 日志追踪状态：追踪期累积的错误/插件日志条目（上限 200 条，持久化
/// 跨重启）——**全系统错误日志的唯一归口**。
class TraceLogState {
  const TraceLogState({this.entries = const []});

  final List<DiagEntry> entries;

  TraceLogState copyWith({List<DiagEntry>? entries}) =>
      TraceLogState(entries: entries ?? this.entries);
}

/// 格式化日志时间戳（`YYYY-MM-DD HH:mm:ss`）。
String formatLogTime(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
      '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
}

/// 日志追踪控制器：**全系统错误与插件日志唯一归口**。
/// 支持时间戳倒序展示、单条/批量删除、一键导出与一键复制；
/// 当 [logPersistProvider] 打开时同步落盘单个 100MB 循环文件 `trace.log`。
class TraceLogController extends Notifier<TraceLogState> {
  static const _listKey = 'diag.trace.log';
  static const _cap = 200;

  Future<void> _serial = Future<void>.value();

  @override
  TraceLogState build() {
    // keepAlive：同 DiagnosticsController——后台记录场景下 auto-dispose
    // 会让日志入册中途炸掉（记录静默丢失）。
    ref.keepAlive();
    _serial = _load();
    return const TraceLogState();
  }

  Future<void> _load() async {
    try {
      final s = ref.read(settingsServiceProvider);
      final raw = await s.getString(_listKey);
      final entries = (raw == null || raw.isEmpty)
          ? const <DiagEntry>[]
          : ((jsonDecode(raw) as List)
              .whereType<Map<String, dynamic>>()
              .map(DiagEntry.fromJson)
              .toList());
      state = TraceLogState(entries: entries);
    } on Object {
      // 诊断自身失败不打扰主流程
    }
  }

  Future<void> _persist(List<DiagEntry> entries) async {
    try {
      await ref
          .read(settingsServiceProvider)
          .setString(
              _listKey,
              entries.isEmpty
                  ? ''
                  : jsonEncode([for (final e in entries) e.toJson()]));
    } on Object {
      // 持久化失败不阻断
    }
  }

  /// 记录一条（错误/插件沙箱日志）。归口唯一入口——诊断漏斗与插件
  /// 日志都从这里落册；开启持久化开关时同步落单个 100MB 循环文件。
  Future<void> record(String source, Object error, [StackTrace? st]) {
    final run = _serial.then((_) async {
      final detail = st == null
          ? '$error'
          : '$error\n${st.toString().split('\n').take(6).join('\n')}';
      final now = DateTime.now();
      final entries = [
        ...state.entries,
        DiagEntry(at: now, source: source, detail: detail),
      ];
      if (entries.length > _cap) {
        entries.removeRange(0, entries.length - _cap);
      }
      state = state.copyWith(entries: entries);
      await _persist(entries);
      // 日志文件（单个 100MB 循环）：仅在持久化开关打开时写入
      if (ref.read(logPersistProvider)) {
        unawaited(ref
            .read(logFileWriterProvider.future)
            .then((w) =>
                w.writeLine('── ${formatLogTime(now)} · $source\n$detail\n'))
            .catchError((Object _) {}));
      }
    });
    _serial = run.catchError((Object _) {});
    return run;
  }

  /// 按时间倒序格式化日志文本（一键复制 / 一键导出共用）。
  String copyText([List<DiagEntry>? subset]) {
    final list = (subset ?? state.entries).reversed.toList();
    if (list.isEmpty) {
      return 'iA-Music 日志 · 无错误日志';
    }
    return 'iA-Music 日志 · ${list.length} 条\n'
        '${list.map((e) => '── ${formatLogTime(e.at)} · ${e.source}\n${e.detail}').join('\n\n')}';
  }

  /// 删除单条（索引为正序 [state.entries] 下标）。
  Future<void> removeAt(int index) => removeIndices({index});

  /// 批量删除（索引集合为正序 [state.entries] 下标）。
  Future<void> removeIndices(Set<int> indices) async {
    if (indices.isEmpty) {
      return;
    }
    final next = [
      for (var i = 0; i < state.entries.length; i++)
        if (!indices.contains(i)) state.entries[i],
    ];
    state = state.copyWith(entries: next);
    await _persist(next);
    if (next.isEmpty) {
      unawaited(ref.read(diagnosticsProvider.notifier).clear());
    }
  }

  Future<void> clear() async {
    state = state.copyWith(entries: const []);
    await _persist(const []);
    unawaited(ref.read(diagnosticsProvider.notifier).clear());
    unawaited(ref
        .read(logFileWriterProvider.future)
        .then((w) => w.clear())
        .catchError((Object _) {}));
  }
}

final traceLogProvider =
    NotifierProvider<TraceLogController, TraceLogState>(TraceLogController.new);

/// 全局挂钩：Flutter 框架异常 + 未捕获异步异常 → 诊断记录。
/// diagnostics.record 内部会把错误同步进日志追踪（单漏斗，避免双写）。
/// 在 main() 的 ProviderScope 之上调用一次。
void installDiagnostics(ProviderContainer container) {
  void rec(String s, Object e, StackTrace? st) =>
      container.read(diagnosticsProvider.notifier).record(s, e, st);

  FlutterError.onError = (details) {
    rec('Flutter', details.exception, details.stack);
    // 保留默认控制台输出（debug 可见）
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    // Riverpod 的 ProviderDisposedException = provider 在加载中被停止监听，
    // 是正常生命周期事件（riverpod 自身如此说明），不进诊断打扰用户。
    if (e.runtimeType.toString() == 'ProviderDisposedException') {
      return true;
    }
    rec('未捕获', e, st);
    return true;
  };
}
