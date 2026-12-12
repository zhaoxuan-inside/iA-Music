/// 本地语音识别（Whisper TFLite）模型配置。
library;

const String kAsrDefaultModel = 'whisper-tiny-v1';
const String kAsrModelActiveKey = 'models.asr.active';
const String kAsrAssetPath = 'assets/models/whisper-tiny.zbin';

const String kAsrVocabId = 'whisper-vocab-multilingual-v1';
const String kAsrVocabAssetPath = 'assets/models/whisper_vocab_multilingual.zbin';

/// 单曲语音识别最大处理时长（秒）。
const int kAsrMaxSeconds = 240;

// 完整性校验锚（与 assets/models/ 下工件一致；0 表示跳过严格字节校验，待首次实测锁定）
const int kAsrModelBytes = 41484624;
const String kAsrModelSha256 =
    'e5e346039a093d650a5f273871c3253c3b8ed11cd87b6047730949efcd47e47b';

const int kAsrVocabBytes = 572421;
const String kAsrVocabSha256 =
    '27320aaa83a8ebc630f4c96670cd819d4bcacb66b66d2b9417bbfb95d79a9fcd';
