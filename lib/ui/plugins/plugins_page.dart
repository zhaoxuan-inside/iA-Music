/// 插件子页：已装磁贴墙 + 添加磁贴 + 市场安装（docs/PLUGIN.md）。
/// 宿主零平台代码——外部平台能力全部来自这里安装的插件。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/design_tokens.dart';
import '../../state/collect_providers.dart';
import '../../state/plugin_providers.dart';
import '../../state/tile_config.dart';
import '../components/kit/live_tile.dart';
import '../layout/sub_header.dart';
import '../shared/ui_kit.dart';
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

  /// 磁贴墙：全局磁贴框架——首位添加磁贴 + 已装插件；三档尺寸可编辑、
  /// 双面可定住、底色可自定义（settings KV 持久化）。
  Widget _tileWall(BuildContext context, PluginsState st) {
    final pageCfg =
        ref.watch(tileConfigProvider).value?['plugins'] ?? const {};
    return TileWall(
      pageId: 'plugins',
      unitColumns: 2,
      spacing: 14,
      specs: [
        // 添加磁贴（单面，置首）
        TileSpec(
          tileId: 'add',
          defaultSize: TileSize.small,
          defaultColor: IaColors.canvas,
          defaultPinned: true,
          onTap: () => _addActions(st),
          cover: (ctx, side, onColor, size) => Stack(
            children: [
              Container(
                decoration: BoxDecoration(
                    border:
                        Border.all(color: IaColors.hairlineStrong)),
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
                              fontSize: 11, color: IaColors.textLow)),
                  ],
                ),
              ),
            ],
          ),
        ),
        for (final p in st.installed)
          TileSpec(
            tileId: p.manifest.id,
            defaultSize: TileSize.small,
            defaultColor: pluginCoverBaseColor(
                p.manifest.id, _pluginCover(context, p.manifest.id)),
            onTap: () => Navigator.of(context).push(zuneRoute<void>(
                builder: (_) => PluginConfigPage(pluginId: p.manifest.id))),
            cover: (ctx, side, onColor, size) =>
                pluginCoverCustomOverride(pageCfg, p.manifest.id)
                    ? Container(
                        alignment: Alignment.center,
                        child: Icon(
                            _glyph(p.manifest.id,
                                p.manifest.activeCapabilities),
                            size: side > 120 ? 44 : 30,
                            color: onColor),
                      )
                    : (pluginCover(ctx, p.manifest.id, side, onColor) ??
                        Container(
                          alignment: Alignment.center,
                          child: Icon(
                              _glyph(p.manifest.id,
                                  p.manifest.activeCapabilities),
                              size: side > 120 ? 44 : 30,
                              color: onColor),
                        )),
            // 小正方形档数据面：名称 + 版本大字 + 状态行（禁用/启停在小
            // 档也要可见）。
            name: (ctx, side, onColor, size) => Container(
              padding: const EdgeInsets.all(IaSpacing.l),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.manifest.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: IaType.semibold,
                          color: onColor.withValues(alpha: 0.85))),
                  const SizedBox(height: IaSpacing.xs),
                  Text('v${p.manifest.version}',
                      style: TextStyle(
                          fontSize: 30,
                          height: 1,
                          fontWeight: IaType.light,
                          color: p.enabled
                              ? onColor
                              : onColor.withValues(alpha: 0.5),
                          fontFeatures: const [FontFeature.tabularFigures()])),
                  const SizedBox(height: IaSpacing.xs),
                  if (!p.enabled)
                    Text('已禁用',
                        style: TextStyle(
                            fontSize: 11.5,
                            color: IaColors.error.withValues(alpha: 0.8))),
                ],
              ),
            ),
            // 长/大档：完整信息面（能力 + 启停 + 可用状态 + 备注）——
            // 三份数据绑定的长/大档，大磁贴用足面积。
            infoWide: (ctx, side, onColor) =>
                _PluginInfoFace(p: p, side: side, onColor: onColor),
            infoLarge: (ctx, side, onColor) =>
                _PluginInfoFace(p: p, side: side, onColor: onColor, large: true),
          ),
      ],
    );
  }

  IaPalette pOf(BuildContext ctx) =>
      Theme.of(ctx).extension<IaPalette>()!;

  /// 程序化封面色：accent 家族内按 id 分档明度（-2..2 档 × 4.5%）。
  Color _pluginCover(BuildContext context, String id) {
    final accent = Theme.of(context).extension<IaPalette>()!.accent;
    final hsl = HSLColor.fromColor(accent);
    final step = (id.hashCode.abs() % 5) - 2;
    return hsl
        .withLightness((hsl.lightness + step * 0.045).clamp(0.0, 1.0))
        .toColor();
  }

  /// 插件代号图形：知名源按身份给图形，未知 id 按能力回退。
  IconData _glyph(String id, List<String> caps) {
    final g = id.toLowerCase();
    if (g.contains('bilibili')) {
      return Icons.live_tv;
    }
    if (g.contains('youtube')) {
      return Icons.ondemand_video;
    }
    if (g.contains('jamendo')) {
      return Icons.music_note;
    }
    if (g.contains('audius')) {
      return Icons.headphones;
    }
    if (g.contains('archive')) {
      return Icons.local_library;
    }
    if (g.contains('librivox')) {
      return Icons.auto_stories;
    }
    if (g.contains('podcast')) {
      return Icons.podcasts;
    }
    if (g.contains('subsonic')) {
      return Icons.library_music;
    }
    if (g.contains('demo')) {
      return Icons.science;
    }
    return g.contains('source') || caps.contains('source')
        ? Icons.music_note
        : Icons.extension;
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
        backgroundColor: IaColors.canvas,
        title: const Text('从 URL 安装插件', style: TextStyle(fontSize: 16.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(fontSize: 14, color: IaColors.textHi),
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
        backgroundColor: IaColors.canvas,
        title: const Text('市场索引 URL', style: TextStyle(fontSize: 16.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(fontSize: 14, color: IaColors.textHi),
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
      backgroundColor: IaColors.canvas,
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
                  style: TextStyle(fontSize: 13.5, color: IaColors.textLow)),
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
                                    color: IaColors.textHi)),
                            Text('v${e.version}',
                                style: TextStyle(
                                    fontSize: 12.5, color: IaColors.textLow)),
                            if (e.notes.isNotEmpty)
                              Text(e.notes,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      color: IaColors.textLow)),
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
  const _PluginInfoFace(
      {required this.p, required this.side, required this.onColor, this.large = false});

  final InstalledPlugin p;
  final double side;
  final Color onColor;
  final bool large;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSource = p.manifest.activeCapabilities.contains('source');
    final ready = ref.watch(sourceReadinessProvider(p.manifest.id)).value;
    String status;
    Color statusColor;
    if (!p.enabled) {
      status = '已禁用';
      statusColor = IaColors.error.withValues(alpha: 0.8);
    } else if (!isSource) {
      status = '工具 · 无站点';
      statusColor = onColor.withValues(alpha: 0.55);
    } else if (ready == null) {
      status = '检查中…';
      statusColor = onColor.withValues(alpha: 0.55);
    } else {
      status = ready.statusLabel;
      statusColor = ready.healthy ? const Color(0xFF7CCB4E) : IaColors.error;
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
          if (p.manifest.notes.isNotEmpty && large) ...[
            const SizedBox(height: IaSpacing.xs),
            Text(p.manifest.notes,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 11, color: onColor.withValues(alpha: 0.55))),
          ],
        ],
      ),
    );
  }
}
