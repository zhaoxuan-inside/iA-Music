/// 存储子页：音乐目录交互式管理（添加/移除/重扫）+ 曲库统计 + 索引状态。
///
/// 唯一入口 = 设置页直达；风格与 Hub 页同基线（PageHeader 固定页头，
/// 无返回钮——返回走系统手势）。诊断/日志展示统一收敛到「关于」页。
library;

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../shared/diagnostics_state.dart';
import '../library/library_state.dart';
import 'scan_state.dart';
import '../../ui-base/widgets/scan_ring.dart';
import '../../ui-base/widgets/tri_state_bar.dart';
import '../../ui-base/ui_kit.dart';
import 'directory_picker_page.dart';

/// 存储子页：音乐文件夹管理（添加/移除/重扫）+ 曲库统计。
class StorageSubPage extends ConsumerStatefulWidget {
  const StorageSubPage({super.key});

  @override
  ConsumerState<StorageSubPage> createState() => _StorageSubPageState();
}

class _StorageSubPageState extends ConsumerState<StorageSubPage> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final count = ref.watch(trackCountProvider).value ?? 0;
    final roots = ref.watch(rootsProvider).value ?? const [];
    final scan = ref.watch(scanProvider);
    final p = Theme.of(context).extension<IaPalette>()!;

    Future<void> add() async {
      final ok =
          await ref.read(scanProvider.notifier).ensureAudioPermission();
      if (!ok) {
        if (context.mounted) {
          showWpToast(context, title: '存储', message: '存储权限未授予——先在系统设置中允许', isError: true);
        }
        return;
      }
      if (!context.mounted) {
        return;
      }
      final picked = await Navigator.of(context).push<String>(
          zuneRoute(builder: (_) => const DirectoryPickerPage()));
      if (picked == null) {
        return;
      }
      setState(() => _busy = true);
      String result;
      try {
        result = await ref.read(scanProvider.notifier).addRoot(picked);
      } on Object catch (e, st) {
        result = '';
        if (context.mounted) {
          showWpToast(context, title: '存储', message: '添加目录失败：$e', isError: true);
          unawaited(ref
              .read(diagnosticsProvider.notifier)
              .record('添加目录', e, st));
        }
      }
      if (!context.mounted) {
        return;
      }
      setState(() => _busy = false);
      final err = ref.read(scanProvider).lastError;
      if (err != null) {
        showWpToast(context,
            title: '存储 · 扫描失败', message: err, isError: true);
        return;
      }
      showWpToast(context,
          title: '存储',
          message: result == 'exists'
              ? '文件夹已存在，已重新扫描'
              : '已添加文件夹并完成扫描');
    }

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: HubPage(
        header: const PageHeader(
          kicker: '设置',
          title: '存储',
        ),
        children: [
          const SectionLabel('音乐文件夹'),
          const SizedBox(height: IaSpacing.m),
          for (final r in roots)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onLongPress: () => showWpMenu(context, title: r.path, items: [
                  (
                    '移除此文件夹',
                    () => unawaited(_confirmRemoveRoot(context, r.id, r.path)),
                  ),
                  (
                    '立即重扫此文件夹',
                    () async {
                      setState(() => _busy = true);
                      try {
                        await ref
                            .read(scanProvider.notifier)
                            .addRoot(r.path); // 已存在路径 = 重扫
                      } on Object catch (e) {
                        if (context.mounted) {
                          showWpToast(context,
                              title: '存储 · 重扫失败', message: '$e', isError: true);
                        }
                      }
                      if (!context.mounted) {
                        return;
                      }
                      setState(() => _busy = false);
                      final err = ref.read(scanProvider).lastError;
                      if (err != null) {
                        showWpToast(context,
                            title: '存储 · 扫描失败', message: err, isError: true);
                      } else {
                        showWpToast(context, title: '存储', message: '扫描完成');
                      }
                    },
                  ),
                ]),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: IaSpacing.m, vertical: IaSpacing.l),
                  decoration: BoxDecoration(
                      border:
                          Border(bottom: BorderSide(color: context.ia.hairline))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(r.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: IaType.list, color: context.ia.textHi)),
                      ),
                      Text('音乐文件夹',
                          style:
                              TextStyle(fontSize: 13.5, color: context.ia.textLow)),
                      const SizedBox(width: IaSpacing.xs),
                      IconButton(
                        icon: Icon(Icons.delete_outline,
                            size: 18, color: context.ia.textLow),
                        tooltip: '移除此文件夹',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                            minWidth: 32, minHeight: 32),
                        onPressed: _busy
                            ? null
                            : () => unawaited(
                                _confirmRemoveRoot(context, r.id, r.path)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (roots.isEmpty)
            Text('尚未添加音乐文件夹——点下方按钮手动选择',
                style: TextStyle(fontSize: 13.5, color: context.ia.textLow)),
          const SizedBox(height: IaSpacing.m),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _busy ? null : add,
              child: _busy
                  ? Text('扫描中…',
                      style:
                          TextStyle(fontSize: 14.5, color: context.ia.textHi))
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add, size: 18, color: context.ia.textHi),
                        const SizedBox(width: 6),
                        Text('添加音乐文件夹',
                            style: TextStyle(
                                fontSize: 14.5, color: context.ia.textHi)),
                      ],
                    ),
            ),
          ),
          if (scan.scanning) ...[
            const SizedBox(height: IaSpacing.m),
            Text(scan.total > 0
                ? '扫描中 ${scan.done}/${scan.total}'
                : '扫描中…',
                style: TextStyle(fontSize: 13.5, color: p.accent)),
            const SizedBox(height: IaSpacing.s),
            HairlineProgress(
              fraction: scan.total > 0 ? scan.done / scan.total : 0.0,
              color: p.accent,
            ),
          ],
          const SizedBox(height: IaSpacing.xl),
          const SectionLabel('曲库统计'),
          const SizedBox(height: IaSpacing.m),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: IaSpacing.m, vertical: IaSpacing.l),
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: context.ia.hairline))),
            child: Row(
              children: [
                Text('歌曲数量',
                    style:
                        TextStyle(fontSize: IaType.list, color: context.ia.textHi)),
                const Spacer(),
                Text('$count 首',
                    style: TextStyle(fontSize: 13.5, color: context.ia.textLow)),
              ],
            ),
          ),
          const SizedBox(height: IaSpacing.l),
          // ── 扫描环形图：上次扫描四段（新入库/更新/缺失/复活）+ 扫描中实时进度 ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ScanRing(
                ins: scan.lastIns,
                upd: scan.lastUpd,
                miss: scan.lastMiss,
                rev: scan.lastRev,
                scanning: scan.scanning,
                done: scan.done,
                total: scan.total,
                accent: p.accent,
              ),
              const SizedBox(width: IaSpacing.xl),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, (color, label)) in scanSegments(p.accent, context.ia).indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Container(width: 8, height: 8, color: color),
                            const SizedBox(width: IaSpacing.s),
                            Text(label,
                                style: TextStyle(
                                    fontSize: 13.5, color: context.ia.textMid)),
                            const Spacer(),
                            Text('${scanCounts(scan)[i]}',
                                style: TextStyle(
                                    fontSize: 13.5, color: context.ia.textHi)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: IaSpacing.m),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _busy || scan.scanning
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await ref.read(scanProvider.notifier).rescanAll();
                      } on Object catch (e) {
                        if (context.mounted) {
                          showWpToast(context,
                              title: '存储 · 重扫失败', message: '$e', isError: true);
                        }
                      }
                      if (!context.mounted) {
                        return;
                      }
                      setState(() => _busy = false);
                      final err = ref.read(scanProvider).lastError;
                      if (err != null) {
                        showWpToast(context,
                            title: '存储 · 扫描失败', message: err, isError: true);
                      } else {
                        showWpToast(context, title: '存储', message: '全量重扫完成');
                      }
                    },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.refresh, size: 18, color: context.ia.textHi),
                  const SizedBox(width: 6),
                  Text('全量重扫',
                      style:
                          TextStyle(fontSize: 14.5, color: context.ia.textHi)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemoveRoot(
      BuildContext context, int rootId, String path) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.ia.panel,
        shape: const RoundedRectangleBorder(),
        title: Text('移除音乐文件夹？',
            style: TextStyle(
                fontSize: 19,
                fontWeight: IaType.light,
                color: context.ia.textHi)),
        content: Text(
            '将从曲库移除「$path」下的歌曲和记录，本地文件不会被删除。',
            style: TextStyle(
                fontSize: 14.5, height: 1.5, color: context.ia.textMid)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: context.ia.textLow)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('删除', style: TextStyle(color: context.ia.error)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(scanProvider.notifier).removeRoot(rootId);
    if (context.mounted) {
      showWpToast(context, title: '存储', message: '已移除：$path');
    }
  }
}

/// 环形图四段计数（与 scanSegments 颜色序一一对应）。
List<int> scanCounts(ScanState scan) =>
    [scan.lastIns, scan.lastUpd, scan.lastMiss, scan.lastRev];
