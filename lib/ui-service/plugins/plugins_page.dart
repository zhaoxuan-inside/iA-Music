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
import '../../ui-base/ui_kit.dart';
import 'plugin_config_page.dart';
import 'plugin_covers.dart';

/// 插件子页：磁贴墙（已装插件 + 添加磁贴）+ 市场列表。
/// 磁贴点击进配置页；添加磁贴收口扫描导入 / 链接安装 / 市场源。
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
                  child: Text('添加插件',
                      style: TextStyle(
                          fontSize: side > 120 ? 14 : 12,
                          color: onColor)),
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
            covers: [
              (ctx, side, onColor) => _PluginCoverFace(
                    plugin: p,
                    glyph: _pluginGlyph(
                        p.manifest.id, p.manifest.activeCapabilities),
                    baseColor: pluginCoverBaseColor(
                        p.manifest.id,
                        kWpPalette[
                                p.manifest.id.hashCode.abs() % kWpPalette.length]
                            .value),
                  ),
            ],
            // 小档数据面：名称 + 版本 + 状态行（side 自适应）。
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
                    ],
                  ],
                ),
              );
            },
            // 宽/竖/大档：完整信息面。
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
        content: Text('本地插件文件与登录凭据将一并清除；已入库的歌曲不受影响。',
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

  IaPalette pOf(BuildContext ctx) => Theme.of(ctx).extension<IaPalette>()!;

  /// 「添加插件」磁贴信息面。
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
          Text('添加',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: IaType.semibold,
                  letterSpacing: 1.8,
                  color: pOf(ctx).accent)),
          SizedBox(height: big ? IaSpacing.s : IaSpacing.xs),
          Text('添加插件',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: large ? 20 : (big ? 16 : 13),
                  height: 1.25,
                  fontWeight: IaType.light,
                  color: onColor)),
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

  /// 插件扁平矢量图标：简洁反映源/插件内核含义，避免系统彩色 emoji。
  IconData _pluginGlyph(String id, List<String> caps) {
    final g = id.toLowerCase();
    if (g.contains('bilibili') || g.contains('youtube')) {
      return Icons.smart_display_outlined;
    }
    if (g.contains('jamendo')) {
      return Icons.music_note_outlined;
    }
    if (g.contains('audius')) {
      return Icons.headphones_outlined;
    }
    if (g.contains('archive')) {
      return Icons.inventory_2_outlined;
    }
    if (g.contains('librivox')) {
      return Icons.auto_stories_outlined;
    }
    if (g.contains('podcast')) {
      return Icons.podcasts_outlined;
    }
    if (g.contains('subsonic')) {
      return Icons.library_music_outlined;
    }
    if (g.contains('demo')) {
      return Icons.science_outlined;
    }
    return g.contains('source') || caps.contains('source')
        ? Icons.music_note_outlined
        : Icons.extension_outlined;
  }

  void _addActions(PluginsState st) {
    showWpMenu(context, title: '添加插件', items: [
      (
        '扫描导入',
        () => ref.read(pluginsProvider.notifier).importLocal(),
      ),
      ('从链接安装…', _installFromUrlDialog),
      ('插件市场源…', _marketDialog),
    ]);
  }

  void _installFromUrlDialog() {
    final ctrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: context.ia.canvas,
        title: const Text('从链接安装插件', style: TextStyle(fontSize: 16.5)),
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

  Future<void> _marketDialog() async {
    final ctrl = TextEditingController(
        text: await ref.read(marketUrlProvider.future));
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: context.ia.canvas,
        title: const Text('插件市场地址', style: TextStyle(fontSize: 16.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(fontSize: 14, color: context.ia.textHi),
          decoration: const InputDecoration(hintText: '输入插件市场链接'),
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

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: HubPage(
        header: const PageHeader(
          kicker: '设置',
          title: '插件',
        ),
        children: [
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
            Text('还没有插件——点上方「添加插件」添加',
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
    );
  }
}

/// WP / Metro 风格插件封面面：纯平饱和色 + 居中矢量图标 + 底部名称/版本 + 顶部状态条。
/// 响应 [TileCustomColorScope] 自定义底色，保持与整套应用一致的直角扁平几何美学。
class _PluginCoverFace extends ConsumerWidget {
  const _PluginCoverFace({
    required this.plugin,
    required this.glyph,
    required this.baseColor,
  });

  final InstalledPlugin plugin;
  final IconData glyph;
  final Color baseColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final custom = TileCustomColorScope.maybeOf(context);
    final bg = custom ?? tileFaceColor(baseColor);
    final on = tileFaceOnColor(bg);
    final isSource = plugin.manifest.activeCapabilities.contains('source');
    final ready = (plugin.enabled && isSource)
        ? ref.watch(sourceReadinessProvider(plugin.manifest.id)).value
        : null;
    final blocked = ready != null && !ready.healthy;

    return LayoutBuilder(builder: (context, box) {
      final minSide =
          box.maxWidth < box.maxHeight ? box.maxWidth : box.maxHeight;
      final compact = minSide < 110;
      final iconSize = compact ? 26.0 : 38.0;

      return Container(
        color: bg,
        padding: EdgeInsets.all(compact ? 8 : 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 顶部：类型标签 + 禁用标记
            Row(
              children: [
                Text(
                  isSource ? '音乐源' : '工具',
                  style: TextStyle(
                    fontSize: compact ? 9.5 : 11,
                    fontWeight: IaType.semibold,
                    letterSpacing: 1.0,
                    color: on.withValues(alpha: 0.68),
                  ),
                ),
                const Spacer(),
                if (!plugin.enabled || blocked)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    color: Colors.black.withValues(alpha: 0.25),
                    child: Text(
                      !plugin.enabled ? '已禁用' : '不可用',
                      style: TextStyle(
                        fontSize: 9.5,
                        color: on.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
              ],
            ),
            // 中部：居中扁平矢量图标（无多余水印与立体阴影）
            Expanded(
              child: Center(
                child: Icon(
                  glyph,
                  size: iconSize,
                  color: plugin.enabled ? on : on.withValues(alpha: 0.45),
                ),
              ),
            ),
            // 底部：插件名称 + 版本号
            Text(
              plugin.manifest.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 12.5 : 17,
                height: 1.15,
                fontWeight: IaType.light,
                color: plugin.enabled ? on : on.withValues(alpha: 0.6),
              ),
            ),
            if (!compact) ...[
              const SizedBox(height: 2),
              Text(
                'v${plugin.manifest.version}',
                style: TextStyle(
                  fontSize: 11,
                  color: on.withValues(alpha: 0.62),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      );
    });
  }
}

/// 插件信息面（长/大档数据绑定）。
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
      status = '本地工具';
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
          Text('${isSource ? '音乐源' : '工具'} · $status',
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
