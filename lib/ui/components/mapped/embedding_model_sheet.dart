/// 嵌入模型配置面板（共享组件）：登记模型**全列表**（点选切换）+
/// 更换本地 .tflite + 自定义模型删除 + 恢复内置。
///
/// 两个入口：存储页「嵌入模型」行、歌曲处理页**向量磁贴点入**（配置
/// 直达——模型没就绪时在磁贴上排障不如直接进配置换模型）。放
/// components/mapped（自带映射复合组件域：允许 state，禁页面域）——
/// 页面域互不认识的守卫由此保持，两页面共享同一面板而非互相 import。
///
/// 语义：生效模型按 settings KV `models.embedding.active`（空 = 内置）；
/// 更换按内容哈希登记（`custom-<hash8>`）——向量池按 model 列过滤，换 id
/// 即换池，旧向量保留、重跑补全自动重算；删除自定义模型清登记 + 删文件。
library;

import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/embedding_config.dart';
import '../../../app/providers.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../state/enrich_controller.dart';
import '../../shared/ui_kit.dart';

/// 打开嵌入模型配置面板（底部弹层；切换/删除即时生效并 invalidate 相关面）。
Future<void> showEmbeddingModelSheet(
    BuildContext context, WidgetRef ref) async {
  final store = await ref.read(modelStoreProvider.future);
  final settings = ref.read(settingsServiceProvider);
  final rawActive = await settings.getString(kEmbeddingModelActiveKey);
  // 归一化生效 id（空 = 内置），列表行比对用
  final current =
      (rawActive == null || rawActive.isEmpty) ? kEmbeddingModel : rawActive;
  if (!context.mounted) {
    return;
  }

  // 切换生效模型（登记行点选与「恢复内置」共用；空 id = 内置）。
  Future<void> activate(String id, String label) async {
    await settings.setString(kEmbeddingModelActiveKey, id);
    ref.invalidate(activeModelIdProvider);
    ref.invalidate(embeddingModelPathProvider);
    ref.invalidate(enrichStagesProvider);
    if (context.mounted) {
      showWpToast(context,
          title: '嵌入模型', message: '已切换：$label（重跑补全重算向量）');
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
                Text('嵌入模型',
                    style: TextStyle(
                        fontSize: IaType.menu,
                        fontWeight: IaType.light,
                        color: IaColors.textHi)),
                const SizedBox(height: IaSpacing.xs),
                Text(
                    current == kEmbeddingModel
                        ? '内置 YAMNet · $kEmbeddingModel'
                        : '自定义 · $current',
                    style: TextStyle(fontSize: 13, color: IaColors.textMid)),
                Text('需兼容 YAMNet 口径（15600 输入 / 1024 维输出）',
                    style:
                        TextStyle(fontSize: 11.5, color: IaColors.textLow)),
              ],
            ),
          ),
          // ── 登记模型全列表：内置 + 历次更换的自定义模型，点选切换 ──
          Flexible(
            child: FutureBuilder<List<ModelFileRow>>(
              future: ref.read(modelFilesProvider.future),
              builder: (ctx, snap) {
                final rows = snap.data ?? const <ModelFileRow>[];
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
                            row.id == kEmbeddingModel
                                ? '内置 YAMNet · $kEmbeddingModel'
                                : '自定义 · ${row.id}',
                            style: TextStyle(
                                fontSize: 14.5, color: IaColors.textHi)),
                        subtitle: Text(
                            '${row.url} · ${(row.sizeBytes / 1048576).toStringAsFixed(1)}MB',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 11.5, color: IaColors.textLow)),
                        onTap: () async {
                          Navigator.of(sheetCtx).pop();
                          await activate(
                              row.id == kEmbeddingModel ? '' : row.id,
                              row.id == kEmbeddingModel
                                  ? '内置 YAMNet'
                                  : row.id);
                        },
                        trailing: row.id == kEmbeddingModel
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    size: 20),
                                tooltip: '删除模型文件',
                                onPressed: () async {
                                  Navigator.of(sheetCtx).pop();
                                  // 删的是生效模型 → 先回内置再清文件
                                  if (current == row.id) {
                                    await settings.setString(
                                        kEmbeddingModelActiveKey, '');
                                  }
                                  await store.remove(row.id);
                                  ref.invalidate(activeModelIdProvider);
                                  ref.invalidate(embeddingModelPathProvider);
                                  ref.invalidate(enrichStagesProvider);
                                  if (context.mounted) {
                                    showWpToast(context,
                                        title: '嵌入模型',
                                        message: '已删除：${row.id}');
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
            title: const Text('更换模型文件（本地 .tflite）'),
            subtitle: const Text('按内容哈希登记为自定义模型'),
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              final files = await FilePicker.pickFiles(
                  type: FileType.custom, allowedExtensions: ['tflite']);
              final path = files.singleOrNull?.path;
              if (path == null) {
                return;
              }
              try {
                final bytes = await File(path).readAsBytes();
                final digest = crypto.sha256.convert(bytes).toString();
                final id = 'custom-${digest.substring(0, 8)}';
                final saved = await store.ensureBundled(
                    id: id,
                    loadBytes: () async => bytes,
                    expectedSha256: digest,
                    sizeBytes: bytes.length,
                    source: 'local:${path.split('/').last}');
                if (saved == null) {
                  throw Exception('模型落盘失败');
                }
                await settings.setString(kEmbeddingModelActiveKey, id);
                ref.invalidate(activeModelIdProvider);
                ref.invalidate(embeddingModelPathProvider);
                ref.invalidate(enrichStagesProvider);
                if (context.mounted) {
                  showWpToast(context,
                      title: '嵌入模型', message: '已切换：$id（重跑补全重算向量）');
                }
              } on Object catch (e) {
                if (context.mounted) {
                  showWpToast(context,
                      title: '嵌入模型 · 更换失败', message: '$e', isError: true);
                }
              }
            },
          ),
          ListTile(
            title: const Text('恢复内置 YAMNet'),
            subtitle: const Text('旧自定义向量保留，不再使用'),
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              await activate('', '内置 YAMNet');
            },
          ),
        ],
      ),
    ),
  );
}
