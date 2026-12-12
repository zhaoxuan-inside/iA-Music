/// SourcePluginHandle.search 测试：关键词原词透传 + 结果形状对齐。
///
/// 「分p」等前/后缀是每源配置（kDefaultSearchAffixes + 用户 settings），
/// 在门面组装——handle 本身只收组装后的原词。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/abstract/plugin_core/plugin_manifest.dart';
import 'package:ia_music/abstract/plugin_core/plugin_registry.dart';
import 'package:ia_music/abstract/plugin_core/plugin_runtime.dart';
import 'package:ia_music/service/collect/source_plugins.dart';

class _RecordingSession implements PluginSession {
  final List<String> searchKeywords = <String>[];
  final List<String> _logs = <String>[];

  @override
  Future<Object?> call(String fn, List<Object?> args, {Duration? timeout}) async {
    if (fn == 'search') {
      searchKeywords.add('${args[0]}');
      return {
        'items': [
          {
            'url': 'https://fake.test/video/BV1',
            'title': '夜曲 分P合集',
            'artist': '测试UP',
            'durationSec': 210,
          },
        ],
      };
    }
    return null;
  }

  @override
  List<String> get logs => _logs;

  @override
  void dispose() {}
}

class _RecordingRuntime implements PluginRuntimePort {
  final _RecordingSession session = _RecordingSession();

  @override
  Future<PluginSession> open(InstalledPlugin plugin) async => session;
}

SourcePluginHandle _handle(PluginRuntimePort runtime) =>
    SourcePluginHandle(runtime, _plugin());

InstalledPlugin _plugin({String id = 'test.rec', String name = '记录源'}) {
  final manifest = PluginManifest(
      id: id, name: name, version: '1.0.0', api: 1,
      capabilities: ['source']);
  return InstalledPlugin(
      manifest: manifest,
      enabled: true,
      installedAt: DateTime(2026),
      filePath: '/tmp/$id.plugin.js',
      sha256: 'test');
}

/// 可编排的会话替身：按函数名注册处理器，记录全部调用名。
class _MapSession implements PluginSession {
  _MapSession();

  final Map<String, Object? Function(List<Object?> args)> handlers = {};
  final List<String> calls = [];
  final List<String> _logs = <String>[];

  @override
  Future<Object?> call(String fn, List<Object?> args,
      {Duration? timeout}) async {
    calls.add(fn);
    final h = handlers[fn];
    if (h == null) {
      return null;
    }
    return h(args);
  }

  @override
  List<String> get logs => _logs;

  @override
  void dispose() {}
}

class _MapRuntime implements PluginRuntimePort {
  _MapRuntime(this.session);
  final _MapSession session;

  @override
  Future<PluginSession> open(InstalledPlugin plugin) async => session;
}

class _NoOpRuntime implements PluginRuntimePort {
  @override
  Future<PluginSession> open(InstalledPlugin plugin) async =>
      throw UnimplementedError();
}

/// 多插件替身：按插件 id 分发不同 runtime（聚合搜索测试用）。
class _MultiRuntime implements PluginRuntimePort {
  _MultiRuntime(this.byId);
  final Map<String, PluginRuntimePort> byId;

  @override
  Future<PluginSession> open(InstalledPlugin plugin) =>
      byId[plugin.manifest.id]!.open(plugin);
}

/// 内存注册表替身（启停对账测试用）。
class _RegistryPluginRegistry implements PluginRegistry {
  _RegistryPluginRegistry(this.plugins);

  List<InstalledPlugin> plugins;

  @override
  Future<List<InstalledPlugin>> list() async => plugins;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('search：无前缀配置时原词透传（分p 等策略归每源配置层）', () async {
    final runtime = _RecordingRuntime();
    final h = _handle(runtime);

    final items = await h.search('夜曲');

    expect(runtime.session.searchKeywords, ['夜曲']);
    expect(items.single['title'], '夜曲 分P合集');
    expect(items.single['durationSec'], 210);
  });

  test('门面 queryFor：按每源配置组装前/后缀（用户词不回显）', () async {
    final session = _MapSession();
    session.handlers['search'] = (_) => {'items': const []};
    final registry = _RegistryPluginRegistry([_plugin()]);
    final sources = SourcePlugins(registry, _MapRuntime(session),
        affixOf: (_) async => ('周杰伦的', '分p'));

    expect(await sources.queryFor(sources.direct, '夜曲'), '周杰伦的夜曲分p');
  });

  test('门面 queryFor：无 affixOf 注入 → 原词透传', () async {
    final sources = SourcePlugins(_RegistryPluginRegistry([]), _NoOpRuntime());
    expect(await sources.queryFor(sources.direct, '夜曲'), '夜曲');
  });

  test('关键词已以「分p」结尾（不分大小写）时不再重复追加——组装层不碰用户词', () async {
    final runtime = _RecordingRuntime();
    final h = _handle(runtime);

    await h.search('夜曲 分P');
    await h.search('夜曲分p');

    expect(runtime.session.searchKeywords, ['夜曲 分P', '夜曲分p']);
  });

  test('插件 health() 报 ok=false → 服务门快速失败（站点不健康不提供服务）', () async {
    final session = _MapSession();
    session.handlers['health'] = (_) => {'ok': false};
    session.handlers['search'] = (_) => fail('不健康时不应触达 search');
    final h = SourcePluginHandle(_MapRuntime(session), _plugin());

    await expectLater(
        h.search('夜曲'),
        throwsA(predicate(
            (Object e) => '$e'.contains('网络自检未通过'))));
    expect(session.calls, contains('health'), reason: '先自检后服务');
    expect(session.calls.where((c) => c == 'search'), isEmpty);
  });

  test('插件 health() 报 ok=true → 照常服务；未定义 health() → 不设门', () async {
    final okSession = _MapSession();
    okSession.handlers['health'] = (_) => {'ok': true};
    okSession.handlers['search'] = (_) => {'items': const []};
    await SourcePluginHandle(_MapRuntime(okSession), _plugin()).search('夜曲');
    expect(okSession.calls, contains('search'));

    final legacySession = _MapSession();
    legacySession.handlers['search'] = (_) => {'items': const []};
    await SourcePluginHandle(_MapRuntime(legacySession), _plugin())
        .search('夜曲');
    expect(legacySession.calls, contains('search'),
        reason: '旧版插件无 health() → 不设门（向后兼容）');
  });

  test('插件 health() 返回 null（旧版替身）→ 不设门，照常服务', () async {
    final session = _MapSession();
    session.handlers['search'] = (_) => {'items': const []};
    final h = SourcePluginHandle(_MapRuntime(session), _plugin());

    await h.search('夜曲');
    expect(session.calls, contains('search'));
  });

  test('禁用插件后 enabled() 对账：句柄缓存不再返回禁用源（关闭启用即停用）',
      () async {
    final plugins = [
      _plugin(id: 'test.a', name: 'A 源'),
      _plugin(id: 'test.b', name: 'B 源'),
    ];
    final registry = _RegistryPluginRegistry(plugins);
    final sources = SourcePlugins(registry, _MultiRuntime({
      'test.a': _MapRuntime(_MapSession()),
      'test.b': _MapRuntime(_MapSession()),
    }));

    expect((await sources.enabled()).map((h) => h.id), ['test.a', 'test.b']);

    // 用户禁用 test.a：不需要任何 reset 调用，下一次枚举即对账生效
    plugins[0] = InstalledPlugin(
        manifest: plugins[0].manifest,
        enabled: false,
        installedAt: plugins[0].installedAt,
        filePath: plugins[0].filePath,
        sha256: plugins[0].sha256);
    expect((await sources.enabled()).map((h) => h.id), ['test.b'],
        reason: '禁用的插件不再被使用');

    // 重新启用：回到名单
    plugins[0] = InstalledPlugin(
        manifest: plugins[0].manifest,
        enabled: true,
        installedAt: plugins[0].installedAt,
        filePath: plugins[0].filePath,
        sha256: plugins[0].sha256);
    expect((await sources.enabled()).map((h) => h.id), ['test.a', 'test.b']);
  });

  test('searchAll：所有插件并行工作，单插件报错不影响其余，报错随事件带回',
      () async {
    final a = _MapSession();
    a.handlers['search'] = (_) => {
          'items': [
            {'url': 'https://a.test/1', 'title': 'A 曲', 'artist': 'A'},
          ],
        };
    final b = _MapSession();
    b.handlers['search'] = (_) => throw Exception('B 站请求失败');
    final registry = _RegistryPluginRegistry([
      _plugin(id: 'test.a', name: 'A 源'),
      _plugin(id: 'test.b', name: 'B 源'),
    ]);
    final sources = SourcePlugins(registry, _MultiRuntime({
      'test.a': _MapRuntime(a),
      'test.b': _MapRuntime(b),
    }));

    final replies = await sources.searchAll('夜曲').toList();

    expect(replies, hasLength(2), reason: '两个插件各自一个回复事件');
    final okReply = replies.singleWhere((r) => r.error == null);
    expect(okReply.pluginId, 'test.a');
    expect(okReply.items.single['title'], 'A 曲');
    final errReply = replies.singleWhere((r) => r.error != null);
    expect(errReply.pluginId, 'test.b');
    expect('${errReply.error}', contains('B 站请求失败'));
  });

  test('运行时限流（429）自动熔断置为不可用，后续请求直接短路，resetHealth 恢复',
      () async {
    var searchCalls = 0;
    final session = _MapSession();
    session.handlers['search'] = (_) {
      searchCalls++;
      throw PluginInvokeException('HTTP 429 请求过于频繁');
    };
    var notified = 0;
    final h = SourcePluginHandle(_MapRuntime(session), _plugin(),
        onAvailabilityChanged: () => notified++);

    await expectLater(
      h.search('夜曲'),
      throwsA(isA<PluginBlockedException>()
          .having((e) => e.kind, 'kind', PluginBlockKind.rateLimited)
          .having((e) => e.reasonLabel, 'reasonLabel', '访问频率受限')),
    );
    expect(searchCalls, 1);
    expect(notified, 1);
    expect(await h.checkHealth(), isFalse);
    expect(h.blockReason, '访问频率受限');

    // 熔断期内再次请求：直接短路，不再调用插件 search
    await expectLater(
        h.search('稻香'), throwsA(isA<PluginBlockedException>()));
    expect(searchCalls, 1, reason: '熔断期不重复发请求');

    // 手动重置恢复
    h.resetHealth();
    expect(notified, 2);
    expect(h.blockReason, isNull);
    expect(await h.checkHealth(), isTrue);
  });

  test('单曲 404 不触发插件熔断；412 校验失败触发熔断', () async {
    final session = _MapSession();
    session.handlers['resolve'] = (args) {
      final url = args.first as String;
      if (url.contains('missing')) {
        throw PluginInvokeException('HTTP 404 资源不存在');
      }
      throw PluginInvokeException('HTTP 412 WBI 签名校验失败');
    };
    final h = SourcePluginHandle(_MapRuntime(session), _plugin());

    // 404 仅失败单曲，不熔断插件
    await expectLater(
        h.resolve('https://x.test/missing'), throwsA(isA<PluginInvokeException>()));
    expect(await h.checkHealth(), isTrue);
    expect(h.blockReason, isNull);

    // 412 校验失败：触发熔断
    await expectLater(
      h.resolve('https://x.test/blocked'),
      throwsA(isA<PluginBlockedException>()
          .having((e) => e.kind, 'kind', PluginBlockKind.verificationFailed)),
    );
    expect(await h.checkHealth(), isFalse);
    expect(h.blockReason, '校验失败');
  });
}
