/// 插件子页：已装磁贴墙 + 添加磁贴 + 市场安装（docs/PLUGIN.md）。
/// 宿主零平台代码——外部平台能力全部来自这里安装的插件。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui-base/theme/design_tokens.dart';
import '../collect/collect_state.dart';
import 'plugin_state.dart';
import '../../ui-base/widgets/tile/live_tile.dart';
import '../shared/tile_wall_connected.dart';
import '../../ui-base/layout/sub_header.dart';
import '../../ui-base/ui_kit.dart';
import 'plugin_config_page.dart';
import 'plugin_covers.dart';

/// 插件子页：磁贴墙（已装插件 + 添加磁贴）+ 市场列表。
/// 磁贴点击进配置页；添加磁贴收口扫描导入 / URL 安装 / 市场索引。
class PluginsPage extends ConsumerStatefulWidget {
  const PluginsPage({super.key});

  @override
  ConsumerState<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends ConsumerState<PluginsPage> {
  @override
  void initState() {
    super.initState();
    // 已存市场索引则自动拉取（磁贴墙下方的市场列表直接就绪）
    ref.read(marketUrlProvider.future).then((url) {
      if (mounted && url.isNotEmpty) {
        ref.read(pluginsProvider.notifier).refreshMarket(url);
      }
    });
  }

  /// 磁贴墙：全局磁贴框架（v2 自由格点）——首位添加磁贴 + 已装插件；
  /// 点击进插件配置详情、×=卸载插件（编辑态）、底色可自定义。
  Widget _tileWall(BuildContext context, PluginsState st) {
    return TileWall(
      pageId: 'plugins',
      spacing: 14,
      specs: [
        // 添加磁贴（双面：正面 + 引导，背面描述文案；置首不可删除）
        TileSpec(
          tileId: 'add',
          defaultColor: context.ia.canvas,
          onTap: () => _addActions(st),
          covers: [
            (ctx, side, onColor) => Stack(
              children: [
                Container(
                  decoration: BoxDecoration(
                      border:
                          Border.all(color: context.ia.hairlineStrong)),
                  alignment: Alignment.center,
                  child: Icon(Icons.add,
                      size: side > 120 ? 34 : 26, color: pOf(ctx).accent),
                ),
                Positioned(
                  left: IaSpacing.m,
                  bottom: IaSpacing.m,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('添加插件',
                          style: TextStyle(
                              fontSize: side > 120 ? 14 : 12,
                              color: onColor)),
                      if (side > 120)
                        Text('扫描 · URL · 市场',
                            style: TextStyle(
                                fontSize: 11, color: context.ia.textLow)),
                    ],
                  ),
                ),
              ],
            ),
          ],
          name: (ctx, side, onColor) =>
              _addInfoFace(ctx, st: st, side: side, onColor: onColor),
          infoWide: (ctx, side, onColor) =>
              _addInfoFace(ctx, st: st, side: side, onColor: onColor),
          infoTall: (ctx, side, onColor) =>
              _addInfoFace(ctx, st: st, side: side, onColor: onColor),
          infoLarge: (ctx, side, onColor) => _addInfoFace(ctx,
              st: st, side: side, onColor: onColor, large: true),
        ),
        for (final p in st.installed)
          TileSpec(
            tileId: p.manifest.id,
            defaultColor: pluginCoverBaseColor(
                p.manifest.id,
                kWpPalette[p.manifest.id.hashCode.abs() % kWpPalette.length]
                    .value),
            onTap: () => Navigator.of(context).push(zuneRoute<void>(
                builder: (_) => PluginConfigPage(pluginId: p.manifest.id))),
            // ×=卸载插件（沙箱文件与 KV 一并清；已装数据面随之消失）
            onDelete: () => _confirmUninstall(p.manifest.id, p.manifest.name),
            // 封面面：**1.0.5 纯饱和色 + 语义字符 logo**（简洁反映插件内核含义）：
            // 已知源取品牌纯色，未知源按 id 哈希取 WP 色板。
            covers: [
              (ctx, side, onColor) => TileCoverFace(
                    title: p.manifest.name,
                    color: pluginCoverBaseColor(
                        p.manifest.id,
                        kWpPalette[
                                p.manifest.id.hashCode.abs() % kWpPalette.length]
                            .value),
                    kicker: 'PLUGIN',
                    logo: _pluginSymbol(
                        p.manifest.id, p.manifest.activeCapabilities),
                  ),
            ],
            // 小档数据面：名称 + 版本 + 状态行（side 自适应——4 列单元
            // 较小，紧凑排；宽单元用大字版）。
            name: (ctx, side, onColor) {
              final big = side > 120;
              return Container(
                padding: EdgeInsets.all(big ? IaSpacing.l : 7),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.manifest.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: big ? 12.5 : 9.5,
                            fontWeight: IaType.semibold,
                            color: onColor.withValues(alpha: 0.85))),
                    SizedBox(height: big ? IaSpacing.xs : 1),
                    if (big)
                      Text('v${p.manifest.version}',
                          style: TextStyle(
                              fontSize: 30,
                              height: 1,
                              fontWeight: IaType.light,
                              color: p.enabled
                                  ? onColor
                                  : onColor.withValues(alpha: 0.5),
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ]))
                    else
                      Text('v${p.manifest.version}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 9,
                              color: p.enabled
                                  ? onColor.withValues(alpha: 0.7)
                                  : context.ia.error.withValues(alpha: 0.8))),
                    if (!big && !p.enabled)
                      Text('已禁用',
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 8.5,
                              color: context.ia.error.withValues(alpha: 0.8))),
                    if (big && !p.enabled) ...[
                      const SizedBox(height: IaSpacing.xs),
                      Text('已禁用',
                          style: TextStyle(
                              fontSize: 11.5,
                              color: context.ia.error.withValues(alpha: 0.8))),
                    ],                  ],
                ),
              );
            },
            // 宽/竖/大档：完整信息面（能力 + 启停 + 可用状态 + 备注）。
            infoWide: (ctx, side, onColor) =>
                _PluginInfoFace(p: p, side: side, onColor: onColor),
            infoTall: (ctx, side, onColor) =>
                _PluginInfoFace(p: p, side: side, onColor: onColor, tall: true),
            infoLarge: (ctx, side, onColor) =>
                _PluginInfoFace(p: p, side: side, onColor: onColor, large: true),
          ),
      ],
    );
  }

  /// 编辑态 ×：卸载插件确认（沙箱目录/KV/登记一并清）。
  Future<void> _confirmUninstall(String id, String name) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.ia.panel,
        shape: const RoundedRectangleBorder(),
        title: Text('卸载插件「$name」？',
            style: TextStyle(
                fontSize: 19,
                fontWeight: IaType.light,
                color: context.ia.textHi)),
        content: Text('插件沙箱文件与登录凭据一并清除；提取过的歌曲不受影响。',
            style: TextStyle(
                fontSize: 14.5, height: 1.5, color: context.ia.textMid)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消', style: TextStyle(color: context.ia.textLow)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('卸载',
                style: TextStyle(
                    color: Theme.of(ctx).extension<IaPalette>()!.accent)),
          ),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    await ref.read(pluginsProvider.notifier).uninstall(id);
    if (mounted) {
      showWpToast(context, title: '插件', message: '已卸载「$name」');
    }
  }

  IaPalette pOf(BuildContext ctx) =>
      Theme.of(ctx).extension<IaPalette>()!;

  /// 「添加插件」磁贴信息面：引导文案 + 导入方式 + 已安装数。
  Widget _addInfoFace(
    BuildContext ctx, {
    required PluginsState st,
    required double side,
    required Color onColor,
    bool large = false,
  }) {
    final big = large || side > 120;
    return Container(
      decoration: BoxDecoration(
          border: Border.all(color: context.ia.hairlineStrong)),
      padding: EdgeInsets.all(big ? IaSpacing.l : IaSpacing.m),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ADD PLUGIN',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: IaType.semibold,
                  letterSpacing: 1.8,
                  color: pOf(ctx).accent)),
          SizedBox(height: big ? IaSpacing.s : IaSpacing.xs),
          Text('添加您喜欢的插件',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: large ? 20 : (big ? 16 : 13),
                  height: 1.25,
                  fontWeight: IaType.light,
                  color: onColor)),
          const SizedBox(height: IaSpacing.xs),
          Text('支持本地扫描、URL 安装与市场订阅',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: big ? 11.5 : 10,
                  height: 1.35,
                  color: context.ia.textLow)),
          if (big) ...[
            const SizedBox(height: IaSpacing.s),
            Text('已安装 ${st.installed.length} 个插件',
                style: TextStyle(
                    fontSize: 11,
                    color: onColor.withValues(alpha: 0.72))),
          ],
        ],
      ),
    );
  }

  /// 插件语义字符 logo：简洁反映源/插件内核含义。
  String _pluginSymbol(String id, List<String> caps) {
    final g = id.toLowerCase();
    if (g.contains('bilibili')) {
      return '▶';
    }
    if (g.contains('youtube')) {
      return '▷';
    }
    if (g.contains('jamendo')) {
      return '♫';
    }
    if (g.contains('audius')) {
      return '◈';
    }
    if (g.contains('archive')) {
      return '▤';
    }
    if (g.contains('librivox')) {
      return '§';
    }
    if (g.contains('podcast')) {
      return '◉';
    }
    if (g.contains('subsonic')) {
      return '⊞';
    }
    if (g.contains('demo')) {
      return '◇';
    }
    return g.contains('source') || caps.contains('source') ? '♫' : '❖';
  }

  /// 添加磁贴菜单：扫描导入 / 从 URL 安装 / 市场索引。
  void _addActions(PluginsState st) {
    showWpMenu(context, title: '添加插件', items: [
      (
        '扫描导入',
        () => ref.read(pluginsProvider.notifier).importLocal(),
      ),
      ('从 URL 安装…', _installFromUrlDialog),
      ('市场索引…', _marketDialog),
    ]);
  }

  /// 从单个 .plugin.js 的 URL 安装。
  void _installFromUrlDialog() {
    final ctrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: context.ia.canvas,
        title: const Text('从 URL 安装插件', style: TextStyle(fontSize: 16.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(fontSize: 14, color: context.ia.textHi),
          decoration:
              const InputDecoration(hintText: 'https://…/xxx.plugin.js'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              ref
                  .read(pluginsProvider.notifier)
                  .installFromUrl(ctrl.text.trim());
            },
            child: const Text('安装'),
          ),
        ],
      ),
    );
  }

  /// 市场索引 URL 配置 + 刷新（URL 记住为默认市场）。
  Future<void> _marketDialog() async {
    final ctrl = TextEditingController(text: await ref.read(marketUrlProvider.future));
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: context.ia.canvas,
        title: const Text('市场索引 URL', style: TextStyle(fontSize: 16.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(fontSize: 14, color: context.ia.textHi),
          decoration: const InputDecoration(
              hintText: '市场索引 JSON 的 URL（可自建仓库）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              ref.read(pluginsProvider.notifier).refreshMarket(ctrl.text);
            },
            child: const Text('刷新'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(pluginsProvider);
    final edge = edgeInsets(context);

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(edge.left, IaSpacing.l, edge.right, 40),
          children: [
            const SubHeader(title: '插件'),
            const SizedBox(height: IaSpacing.xl),
            if (st.message.isNotEmpty) ...[
              Text(st.message,
                  style: TextStyle(
                      fontSize: 13.5,
                      color: Theme.of(context)
                          .extension<IaPalette>()!
                          .accent)),
              const SizedBox(height: IaSpacing.s),
            ],
            // ── 已安装磁贴墙 ──
            const SectionLabel('已安装'),
            const SizedBox(height: IaSpacing.m),
            _tileWall(context, st),
            if (st.installed.isEmpty) ...[
              const SizedBox(height: IaSpacing.s),
              Text('还没有插件——点上方「+」磁贴添加',
                  style: TextStyle(fontSize: 13.5, color: context.ia.textLow)),
            ],
            // ── 插件市场（刷新出条目才出现）──
            if (st.market.isNotEmpty) ...[
              const SizedBox(height: IaSpacing.xl),
              SectionHead(
                  label: '插件市场',
                  meta: st.marketName.isEmpty
                      ? '${st.market.length} 项'
                      : '${st.marketName} · ${st.market.length} 项'),
              const SizedBox(height: IaSpacing.s),
              for (final e in st.market)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: IaSpacing.s),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 名称与版本分行显示
                            Text(e.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: IaType.list,
                                    color: context.ia.textHi)),
                            Text('v${e.version}',
                                style: TextStyle(
                                    fontSize: 12.5, color: context.ia.textLow)),
                            if (e.notes.isNotEmpty)
                              Text(e.notes,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      color: context.ia.textLow)),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: st.busy
                            ? null
                            : () => ref
                                .read(pluginsProvider.notifier)
                                .installFromMarket(e),
                        child: const Text('安装',
                            style: TextStyle(fontSize: 14)),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 插件信息面（长/大档数据绑定）：能力 + 启停 + 可用状态（音频源自检
/// 同一缓存）+ 备注；大档字号整体升一级。
class _PluginInfoFace extends ConsumerWidget {
  const _PluginInfoFace({
    required this.p,
    required this.side,
    required this.onColor,
    this.large = false,
    this.tall = false,
  });

  final InstalledPlugin p;
  final double side;
  final Color onColor;
  final bool large;
  final bool tall;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSource = p.manifest.activeCapabilities.contains('source');
    final ready = ref.watch(sourceReadinessProvider(p.manifest.id)).value;
    String status;
    Color statusColor;
    if (!p.enabled) {
      status = '已禁用';
      statusColor = context.ia.error.withValues(alpha: 0.8);
    } else if (!isSource) {
      status = '工具 · 无站点';
      statusColor = onColor.withValues(alpha: 0.55);
    } else if (ready == null) {
      status = '检查中…';
      statusColor = onColor.withValues(alpha: 0.55);
    } else {
      status = ready.statusLabel;
      statusColor = ready.healthy ? const Color(0xFF7CCB4E) : context.ia.error;
    }
    return Container(
      padding: const EdgeInsets.all(IaSpacing.l),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.manifest.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: large ? 16 : 13.5,
                  fontWeight: IaType.semibold,
                  color: onColor.withValues(alpha: 0.85))),
          const SizedBox(height: IaSpacing.xs),
          Text('v${p.manifest.version}',
              style: TextStyle(
                  fontSize: large ? 44 : 30,
                  height: 1,
                  fontWeight: IaType.light,
                  color: onColor,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(height: IaSpacing.s),
          Text('${isSource ? '音频源' : '工具'} · $status',
              style: TextStyle(fontSize: large ? 13 : 11.5, color: statusColor)),
          if (p.manifest.notes.isNotEmpty && (large || tall)) ...[
            const SizedBox(height: IaSpacing.xs),
            Text(p.manifest.notes,
                maxLines: tall ? 3 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11, color: onColor.withValues(alpha: 0.55))),
          ],
        ],
      ),
    );
  }
}
