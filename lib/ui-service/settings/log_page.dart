/// 二级日志页面（由 关于 > 日志 唯一入口进入）：
/// * 按时间戳倒序展示全系统错误与插件日志；
/// * 支持单条删除、批量选择删除；
/// * 支持一键复制与一键导出（带时间戳文本）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../shared/diagnostics_state.dart';
import '../../ui-base/ui_kit.dart';

class LogPage extends ConsumerStatefulWidget {
  const LogPage({super.key});

  @override
  ConsumerState<LogPage> createState() => _LogPageState();
}

class _LogPageState extends ConsumerState<LogPage> {
  bool _selecting = false;

  /// 已选中的正序下标集合（对应 [TraceLogState.entries] 下标）。
  final Set<int> _selected = <int>{};

  void _toggleSelectMode() {
    setState(() {
      _selecting = !_selecting;
      _selected.clear();
    });
  }

  void _toggleAll(int count) {
    setState(() {
      if (_selected.length == count) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(List.generate(count, (i) => i));
      }
    });
  }

  List<DiagEntry> _targetEntries(List<DiagEntry> entries) {
    if (!_selecting || _selected.isEmpty) {
      return entries;
    }
    return [
      for (var i = 0; i < entries.length; i++)
        if (_selected.contains(i)) entries[i],
    ];
  }

  Future<void> _copyAll(List<DiagEntry> entries) async {
    final text =
        ref.read(traceLogProvider.notifier).copyText(_targetEntries(entries));
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      showWpToast(context,
          title: '日志',
          message: _selecting && _selected.isNotEmpty
              ? '已复制选中的 ${_selected.length} 条日志'
              : '已复制全部日志');
    }
  }

  Future<void> _exportLogs(List<DiagEntry> entries) async {
    final text =
        ref.read(traceLogProvider.notifier).copyText(_targetEntries(entries));
    final bytes = Uint8List.fromList(utf8.encode(text));
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final fileName = 'ia-music-logs-'
        '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}.log';
    try {
      final savedPath = await FilePicker.saveFile(
        dialogTitle: '导出日志',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['log', 'txt'],
        bytes: bytes,
      );
      if (!mounted) {
        return;
      }
      if (savedPath != null && savedPath.toString().isNotEmpty) {
        showWpToast(context, title: '日志导出', message: '已保存到 $savedPath');
      }
    } on Object {
      // 无系统文件保存器环境（如测试宿主）回退写入日志目录
      try {
        final dirs = await ref.read(cacheDirsProvider.future);
        final f = File('${dirs.logs}${Platform.pathSeparator}$fileName');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(bytes, flush: true);
        if (mounted) {
          showWpToast(context, title: '日志导出', message: '已导出到 ${f.path}');
        }
      } on Object catch (e) {
        if (mounted) {
          showWpToast(context, title: '导出失败', message: '$e');
        }
      }
    }
  }

  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) {
      return;
    }
    final count = _selected.length;
    await ref.read(traceLogProvider.notifier).removeIndices({..._selected});
    if (mounted) {
      setState(() {
        _selected.clear();
        _selecting = false;
      });
      showWpToast(context, title: '日志', message: '已删除 $count 条日志');
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(traceLogProvider).entries;
    final persist = ref.watch(logPersistProvider);
    final p = Theme.of(context).extension<IaPalette>()!;
    final edge = edgeInsets(context);
    final btnStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: IaSpacing.s),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              edge.left,
              topInset(context) + IaSpacing.l,
              edge.right,
              0,
            ),
            child: const PageHeader(
              kicker: '关于 · 日志',
              title: '系统日志',
              subtitle: '应用与插件运行日志',
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
                edge.left, IaSpacing.m, edge.right, IaSpacing.s),
            child: Wrap(
              spacing: IaSpacing.s,
              runSpacing: IaSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  style: btnStyle.copyWith(
                    padding: const WidgetStatePropertyAll(
                        EdgeInsets.only(right: IaSpacing.s)),
                  ),
                  onPressed: entries.isEmpty
                      ? null
                      : () => unawaited(_copyAll(entries)),
                  child: Text('一键复制',
                      style: TextStyle(
                          fontSize: 13.5,
                          color: entries.isEmpty
                              ? context.ia.textLow
                              : p.accent)),
                ),
                TextButton(
                  style: btnStyle,
                  onPressed: entries.isEmpty
                      ? null
                      : () => unawaited(_exportLogs(entries)),
                  child: Text('一键导出',
                      style: TextStyle(
                          fontSize: 13.5,
                          color: entries.isEmpty
                              ? context.ia.textLow
                              : context.ia.textHi)),
                ),
                if (!_selecting)
                  TextButton(
                    style: btnStyle,
                    onPressed: entries.isEmpty ? null : _toggleSelectMode,
                    child: Text('批量删除',
                        style: TextStyle(
                            fontSize: 13.5,
                            color: entries.isEmpty
                                ? context.ia.textLow
                                : context.ia.textMid)),
                  )
                else ...[
                  TextButton(
                    style: btnStyle,
                    onPressed: () => _toggleAll(entries.length),
                    child: Text(
                        _selected.length == entries.length ? '取消全选' : '全选',
                        style: TextStyle(
                            fontSize: 13.5, color: context.ia.textHi)),
                  ),
                  TextButton(
                    style: btnStyle,
                    onPressed: _selected.isEmpty
                        ? null
                        : () => unawaited(_deleteSelected()),
                    child: Text('删除 (${_selected.length})',
                        style: TextStyle(
                            fontSize: 13.5,
                            color: _selected.isEmpty
                                ? context.ia.textLow
                                : context.ia.error)),
                  ),
                  TextButton(
                    style: btnStyle,
                    onPressed: _toggleSelectMode,
                    child: Text('完成',
                        style: TextStyle(fontSize: 13.5, color: p.accent)),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: entries.isEmpty
                ? Padding(
                    padding: edge,
                    child: const EmptyState(
                      title: '暂无日志',
                      subtitle: '应用与插件运行期间的错误日志将统一记录在此',
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.fromLTRB(
                        edge.left,
                        IaSpacing.s,
                        edge.right,
                        100 + bottomInset(context)),
                      itemCount: entries.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: context.ia.hairline),
                      itemBuilder: (ctx, revIdx) {
                        // 按时间戳倒序展示（最新在最前）
                        final idx = entries.length - 1 - revIdx;
                        final e = entries[idx];
                        final checked = _selected.contains(idx);
                        return InkWell(
                          onTap: _selecting
                              ? () => setState(() {
                                    checked
                                        ? _selected.remove(idx)
                                        : _selected.add(idx);
                                  })
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: IaSpacing.m),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_selecting)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        right: IaSpacing.m, top: 2),
                                    child: Icon(
                                      checked
                                          ? Icons.check_box
                                          : Icons.check_box_outline_blank,
                                      size: 20,
                                      color: checked
                                          ? p.accent
                                          : context.ia.textLow,
                                    ),
                                  ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(formatLogTime(e.at),
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: p.accent,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures()
                                                ],
                                              )),
                                          const SizedBox(width: IaSpacing.s),
                                          Expanded(
                                            child: Text(e.source,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: IaType.semibold,
                                                    color: context.ia.textHi)),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: IaSpacing.xs),
                                      Text(
                                        e.detail,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          height: 1.45,
                                          color: context.ia.textMid,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (!_selecting)
                                  IconButton(
                                    icon: Icon(Icons.delete_outline,
                                        size: 18, color: context.ia.textLow),
                                    tooltip: '删除此条',
                                    onPressed: () => unawaited(ref
                                        .read(traceLogProvider.notifier)
                                        .removeAt(idx)),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
          ),
        ],
      ),
    );
  }
}
