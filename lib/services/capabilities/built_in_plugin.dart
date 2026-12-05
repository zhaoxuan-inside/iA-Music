/// 内置域插件：与外挂 source 插件同纪律的宿主内能力单元。
///
/// docs/PLUGIN.md §3.1 能力族谱的宿主内实现面——音频源之外的可扩展能力
/// （直链提取 / 指纹识别 / 歌词 / 封面 / 向量）各自成为内置插件：
/// * 平台知识/端点归插件对象——插件自己检查目标服务/资源的健康状态，
///   不健康则暂停本能力服务（与 source 插件 `health()` 同纪律）；
/// * 宿主管调度与纪律：health 缓存门（通过 90s / 未通过 30s 后重测）、
///   报错只进日志不进 UI、门失败快速短路不硬试；
/// * **不进插件中心**：插件页只列文件式外挂插件（registry.json），
///   内置插件是编译期能力，无安装/启停/卸载面。
/// * 测试可经 [probeHook] 注入替身探针；未注入时用子类真实探针。
library;

/// 健康门失败（能力自检未通过 → 调用方快速失败，报错上抛由调用方收口）。
class PluginGateException implements Exception {
  const PluginGateException(this.pluginName, this.detail);

  final String pluginName;
  final String detail;

  @override
  String toString() => '「$pluginName」$detail';
}

class BuiltInPlugin {
  BuiltInPlugin({
    required this.id,
    required this.name,
    this.version = '1.0.0',
    required this.capabilities,
    Future<bool> Function()? probeHook,
  }) : _probeHook = probeHook;

  /// 稳定标识（任务行/路由/诊断的口径；外挂插件 id 命名空间之外）。
  final String id;
  final String name;
  final String version;
  final List<String> capabilities;

  /// 测试注入口（非 null 时 health() 直用替身，不跑真实探针）。
  final Future<bool> Function()? _probeHook;

  DateTime? _healthAt;
  bool _healthOk = true;

  /// 真实自检（子类覆盖）：网络探活/资源就绪检查；抛错 = 不健康。
  Future<bool> runProbe() async => true;

  /// 自检结果（缓存：通过 90s / 未通过 30s 后重测——快速失败 ≠ 永久拉黑）。
  Future<bool> health() async {
    final now = DateTime.now();
    final last = _healthAt;
    if (last != null &&
        now.difference(last) <
            (_healthOk
                ? const Duration(seconds: 90)
                : const Duration(seconds: 30))) {
      return _healthOk;
    }
    final probe = _probeHook ?? runProbe;
    try {
      _healthOk = await probe();
    } on Object {
      _healthOk = false;
    }
    _healthAt = DateTime.now();
    return _healthOk;
  }

  /// 清除健康缓存（手动重试时立即重测）。
  void resetHealth() {
    _healthAt = null;
  }

  /// 服务门：自检未通过 → 快速失败不提供服务（[PluginGateException]）。
  Future<void> gate() async {
    if (await health()) {
      return;
    }
    throw PluginGateException(name, '自检未通过：本能力暂停服务');
  }
}
