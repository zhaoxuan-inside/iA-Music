/// 内置插件 · 向量计算（builtin.yamnet）：音频嵌入（LiteRT + YAMNet
/// 端侧推理）+ 模型就绪自检——模型文件就是本插件的「目标资源」，
/// 就绪位即健康位（下载失败/文件丢失 → 暂停服务，恢复自愈）。
library;

import '../../abstract/contracts/embedding_port.dart';
import 'built_in_plugin.dart';

class YamnetPlugin extends BuiltInPlugin {
  YamnetPlugin({
    required this.port,
    this.resolveModel,
    super.probeHook,
  }) : super(
          id: 'builtin.yamnet',
          name: '向量计算',
          capabilities: const ['embedding'],
        );

  /// 嵌入端口（null = 本环境无推理能力）。
  final EmbeddingPort? port;

  /// 模型路径解析（null = 无需前置解析——测试假端口/内置就绪面）。
  final Future<String?> Function()? resolveModel;

  /// 端口级不可用（原生侧缺失/模型装载失败）后置位：会话内禁用，重启自愈。
  bool disabled = false;

  @override
  Future<bool> runProbe() async {
    if (port == null || disabled) {
      return false;
    }
    final resolve = resolveModel;
    if (resolve == null) {
      return true; // 无需前置解析面（测试假端口）
    }
    return await resolve() != null;
  }

  /// 模型路径就绪解析（null = 模型不可用——调用方诚实中断向量轮）。
  Future<String?> resolveModelPath() async {
    final resolve = resolveModel;
    if (resolve == null) {
      return 'ready';
    }
    return resolve();
  }

  /// 单曲嵌入。端口级不可用 → 置位禁用并返回 null（会话级，不逐曲刷屏）；
  /// 曲目级失败原样上抛（调用方记账重试）。
  Future<AudioEmbedding?> embed(String path, {required int durationMs}) async {
    final p = port;
    if (p == null || disabled) {
      return null;
    }
    final emb = await p.embed(path, durationMs: durationMs);
    if (emb == null) {
      disabled = true;
    }
    return emb;
  }
}
