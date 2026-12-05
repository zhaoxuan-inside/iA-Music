/// 音频源插件站内搜索页（A 层）：搜索 → 结果列表 → 加入提取队列。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import 'collect_state.dart';
import '../shared/diagnostics_state.dart';
import '../../ui-base/ui_kit.dart';

class PlatformSearchPage extends ConsumerStatefulWidget {
  const PlatformSearchPage({required this.pluginId, required this.name, super.key});

  final String pluginId;
  final String name;

  @override
  ConsumerState<PlatformSearchPage> createState() => _PlatformSearchPageState();
}

class _PlatformSearchPageState extends ConsumerState<PlatformSearchPage> {
  final _ctrl = TextEditingController();
  bool _searching = false;
  String? _error;
  List<Map<String, Object?>> _results = const [];

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<IaPalette>()!;
    final edge = edgeInsets(context);

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(edge.left, IaSpacing.m, edge.right, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      autofocus: true,
                      onSubmitted: (_) => _search(),
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: IaType.light,
                          color: context.ia.textHi),
                      decoration: const InputDecoration(
                          hintText: '搜索后回车', border: InputBorder.none),
                    ),
                  ),
                  IconButton(
                    onPressed: _searching ? null : _search,
                    icon: _searching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(Icons.search, color: p.accent),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(edge.left, IaSpacing.s, edge.right, 0),
              child: Text(
                '点结果加入提取队列：音频流下载 → 入曲库（凭据只在插件沙箱）',
                style: TextStyle(fontSize: 13.5, color: context.ia.textLow),
              ),
            ),
            const SizedBox(height: IaSpacing.s),
            if (_error != null)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: edge.left),
                child: Text(_error!,
                    style:
                        TextStyle(fontSize: 14, color: context.ia.error)),
              ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(edge.left, 0, edge.right, 140),
                itemCount: _results.length,
                itemBuilder: (_, i) {
                  final r = _results[i];
                  final title = '${r['title'] ?? ''}';
                  final author = '${r['artist'] ?? ''}';
                  final dur = (r['durationSec'] as num?)?.toInt() ?? 0;
                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _enqueue(r),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: IaSpacing.m, vertical: IaSpacing.m),
                        decoration: BoxDecoration(
                            border: Border(
                                bottom:
                                    BorderSide(color: context.ia.hairline))),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: IaType.list,
                                          color: context.ia.textHi)),
                                  const SizedBox(height: IaSpacing.xs),
                                  Text('$author · ${formatDuration(dur * 1000)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontSize: 13.5,
                                          color: context.ia.textLow)),
                                ],
                              ),
                            ),
                            const SizedBox(width: IaSpacing.m),
                            Icon(Icons.download_for_offline_outlined,
                                size: 20, color: p.accent),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) {
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _results = const [];
    });
    try {
      final handles = await ref.read(sourceHandlesProvider.future);
      final handle = handles.where((h) => h.id == widget.pluginId).firstOrNull;
      if (handle == null) {
        if (mounted) {
          setState(() => _error = '插件未安装或未启用');
        }
        return;
      }
      // 出站关键词按每源前/后缀配置组装（B站默认「分p」等）
      final sources = await ref.read(sourcePluginsProvider.future);
      final out = await handle.search(await sources.queryFor(handle, q));
      if (!mounted) {
        return;
      }
      setState(() {
        _results = out;
        if (out.isEmpty) {
          _error = '没有结果';
        }
      });
    } on Object catch (e) {
      // 插件报错不进 UI——只进诊断日志（诚实可查，不脏屏幕）
      unawaited(
          ref.read(diagnosticsProvider.notifier).record('站内搜索 · ${widget.name}', e));
      if (mounted) {
        setState(() => _error = '没有结果');
      }
    } finally {
      if (mounted) {
        setState(() => _searching = false);
      }
    }
  }

  /// 加入提取队列（真实落库）→ 立即驱动执行器。
  Future<void> _enqueue(Map<String, Object?> r) async {
    final url = '${r['url'] ?? ''}';
    final title = '${r['title'] ?? ''}';
    if (url.isEmpty) {
      return;
    }
    await ref
        .read(collectTasksApiProvider)
        .enqueue(widget.pluginId, url,
            title: title, artist: '${r['artist'] ?? ''}');
    // 驱动执行器（后台跑，进度页可见）
    unawaited(ref.read(collectTasksApiProvider).drive());
    if (mounted) {
      showWpToast(context, title: '收集', message: '已加入提取队列：$title');
    }
  }
}
