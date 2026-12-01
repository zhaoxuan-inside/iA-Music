/// source 契约的宿主侧类型化面：外挂 JS 插件（SourcePluginHandle）与
/// 内置直链源（DirectSourcePlugin）共同实现——提取管道对两者一视同仁。
///
/// 契约全文见 docs/PLUGIN.md §3.2；形状与插件全局函数一一对应
/// （match/resolve/stream/lyrics/search/auth*）。
library;

/// 单个 source 源的契约入口（JS 插件与内置源共用）。
abstract class SourceContract {
  /// 稳定标识（任务行 source 列 / 路由结果 / 结果徽标的口径）。
  String get id;

  /// 展示名（UI 来源徽标/诊断日志）。
  String get name;

  /// URL 归属判定（认领 → 返回 id；不认领/失败 → null）。
  Future<String?> match(String url);

  /// 元数据 + 全部子曲目（{ title, artist, tracks: [...] }）。
  Future<Map<String, Object?>?> resolve(String url);

  /// 音频直链 + 下载所需请求头（{ url, ext, headers? }）。
  Future<Map<String, Object?>?> stream(String trackId);

  /// 歌词（{ synced?, plain? }）或 null。
  Future<Map<String, Object?>?> lyrics(String trackId);

  /// 站内搜索（无搜索能力的源返回空表——聚合搜索按能力跳过）。
  Future<List<Map<String, Object?>>> search(String q);

  Future<String?> authKind();
  Future<Map<String, Object?>?> authStart();
  Future<Map<String, Object?>?> authPoll();
  Future<Map<String, Object?>?> authImport(String header);
  Future<({bool loggedIn, String account})> authStatus();
  Future<void> authLogout();
}
