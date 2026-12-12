/// 语音识别模型配置面板（共享组件）：查看默认 whisper-tiny 与自定义模型，
/// 支持导入本地 .tflite 模型或恢复默认。
library;

import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/asr_config.dart';
import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../../ui-base/ui_kit.dart';
import '../enrich/enrich_state.dart';

/// 打开语音识别模型配置面板（底部弹层）。
Future<void> showAsrModelSheet(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsServiceProvider);
  final store = await ref.read(modelStoreProvider.future);
  final current = await ref.read(activeAsrModelIdProvider.future);
  if (!context.mounted) return;

  Future<void> activate(String idOrEmpty, String label) async {
    await settings.setString(kAsrModelActiveKey, idOrEmpty);
    ref.invalidate(activeAsrModelIdProvider);
    ref.invalidate(asrModelPathProvider);
    ref.invalidate(asrPortProvider);
    ref.invalidate(enrichStagesProvider);
    if (context.mounted) {
      showWpToast(context,
          title: '语音识别模型', message: '已切换：$label（重新运行歌词补全后生效）');
    }
  }

  await showModalBottomSheet<void>(
    context: context,
    shape: const RoundedRectangleBorder(),
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(IaSpacing.l),
            decoration: BoxDecoration(
                border: Border(
                    top: BorderSide(
                        color: Theme.of(sheetCtx)
                            .extension<IaPalette>()!
                            .accent,
                        width: 2))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('语音识别模型',
                    style: TextStyle(
                        fontSize: IaType.menu,
                        fontWeight: IaType.light,
                        color: context.ia.textHi)),
                const SizedBox(height: IaSpacing.xs),
                Text(
                    current == kAsrDefaultModel
                        ? '当前：内置默认模型'
                        : '当前：自定义模型',
                    style: TextStyle(fontSize: 13, color: context.ia.textMid)),
              ],
            ),
          ),
          Flexible(
            child: FutureBuilder<List<ModelFileRow>>(
              future: ref.read(modelFilesProvider.future),
              builder: (ctx, snap) {
                final all = snap.data ?? const <ModelFileRow>[];
                final rows = all
                    .where((r) =>
                        r.id == kAsrDefaultModel ||
                        r.id.startsWith('asr-custom-'))
                    .toList();
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final row in rows)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          row.id == current
                              ? Icons.check_circle
                              : Icons.circle_outlined,
                          size: 20,
                          color:
                              Theme.of(sheetCtx).extension<IaPalette>()!.accent,
                        ),
                        title: Text(
                            row.id == kAsrDefaultModel
                                ? '内置默认模型'
                                : '自定义模型',
                            style: TextStyle(
                                fontSize: 14.5, color: context.ia.textHi)),
                        subtitle: Text(
                            '${(row.sizeBytes / 1048576).toStringAsFixed(1)} MB',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5, color: context.ia.textLow)),
                        onTap: () async {
                          Navigator.of(sheetCtx).pop();
                          await activate(
                              row.id == kAsrDefaultModel ? '' : row.id,
                              row.id == kAsrDefaultModel
                                  ? '内置默认模型'
                                  : '自定义模型');
                        },
                        trailing: row.id == kAsrDefaultModel
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    size: 20),
                                tooltip: '删除模型文件',
                                onPressed: () async {
                                  Navigator.of(sheetCtx).pop();
                                  if (current == row.id) {
                                    await settings.setString(
                                        kAsrModelActiveKey, '');
                                  }
                                  await store.remove(row.id);
                                  ref.invalidate(activeAsrModelIdProvider);
                                  ref.invalidate(asrModelPathProvider);
                                  ref.invalidate(asrPortProvider);
                                  ref.invalidate(enrichStagesProvider);
                                  if (context.mounted) {
                                    showWpToast(context,
                                        title: '语音识别模型',
                                        message: '已删除自定义模型');
                                  }
                                },
                              ),
                      ),
                  ],
                );
              },
            ),
          ),
          ListTile(
            title: const Text('导入本地模型文件'),
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              final files = await FilePicker.pickFiles(
                  type: FileType.custom, allowedExtensions: ['tflite']);
              final path = files.singleOrNull?.path;
              if (path == null) return;
              try {
                final bytes = await File(path).readAsBytes();
                final digest = crypto.sha256.convert(bytes).toString();
                final id = 'asr-custom-${digest.substring(0, 8)}';
                final saved = await store.ensureBundled(
                    id: id,
                    loadBytes: () async => bytes,
                    expectedSha256: digest,
                    sizeBytes: bytes.length,
                    source: 'local:${path.split('/').last}');
                if (saved == null) {
                  throw Exception('模型保存失败');
                }
                await settings.setString(kAsrModelActiveKey, id);
                ref.invalidate(activeAsrModelIdProvider);
                ref.invalidate(asrModelPathProvider);
                ref.invalidate(asrPortProvider);
                ref.invalidate(enrichStagesProvider);
                if (context.mounted) {
                  showWpToast(context,
                      title: '语音识别模型', message: '已切换为自定义模型（重新运行歌词补全后生效）');
                }
              } on Object catch (e) {
                if (context.mounted) {
                  showWpToast(context,
                      title: '语音识别模型 · 更换失败',
                      message: '$e',
                      isError: true);
                }
              }
            },
          ),
          ListTile(
            title: const Text('恢复默认模型'),
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              await activate('', '内置默认模型');
            },
          ),
        ],
      ),
    ),
  );
}
