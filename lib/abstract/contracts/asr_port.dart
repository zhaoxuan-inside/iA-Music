/// 音频转文字（ASR）端口契约：将本地音频转写为 LRC 歌词文本。
///
/// 两级失败语义：
/// * 模型/词表未就绪或原生不可用 → 返回 null；
/// * 单曲解码/推理失败 → 抛错，由调用方记入日志并继续其余曲目。
library;

abstract class AsrPort {
  Future<String?> transcribeToLrc(String path, {required int durationMs});
}
