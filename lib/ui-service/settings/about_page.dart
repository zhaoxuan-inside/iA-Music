/// 关于子页：语言（置顶）+ 应用信息（版本读安装包元数据）+
/// 诊断日志（全系统错误日志唯一归口，点击即复制）。
///
/// 唯一入口 = 设置页直达；风格与 Hub 页同基线（PageHeader 固定页头，
/// 无返回钮——返回走系统手势）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/app_info.dart';
import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../shared/diagnostics_state.dart';
import 'settings_state.dart';
import '../../ui-base/ui_kit.dart';
import 'log_page.dart';

/// 关于子页。
class AboutSubPage extends ConsumerWidget {
  const AboutSubPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 版本读安装包元数据（pubspec version 的构建产物）；加载未完成显示占位
    final pkg = ref.watch(packageInfoProvider).value;
    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: HubPage(
        header: const PageHeader(
          kicker: '应用',
          title: '关于',
          subtitle: '语言 · 版本 · 日志',
        ),
        children: [
          Text(kAppName,
              style: TextStyle(
                  fontSize: IaType.page,
                  fontWeight: IaType.light,
                  letterSpacing: IaType.titleTracking,
                  color: context.ia.textHi)),
          const SizedBox(height: IaSpacing.s),
          Text(kAppTagline,
              style: TextStyle(
                  fontSize: 14, height: 1.5, color: context.ia.textMid)),
          const SizedBox(height: IaSpacing.xl),
          InkWell(
            onTap: () => _languageMenu(context, ref),
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: IaSpacing.m, vertical: IaSpacing.l),
              decoration: BoxDecoration(
                  border:
                      Border(bottom: BorderSide(color: context.ia.hairline))),
              child: Row(
                children: [
                  Text('语言',
                      style: TextStyle(
                          fontSize: IaType.list, color: context.ia.textHi)),
                  const Spacer(),
                  Text(_localeName(ref.watch(settingsProvider).locale),
                      style:
                          TextStyle(fontSize: 13.5, color: context.ia.textLow)),
                  const SizedBox(width: IaSpacing.xs),
                  Icon(Icons.chevron_right,
                      size: 14, color: context.ia.textLow),
                ],
              ),
            ),
          ),
          // 自动播放开关：开 = 启动 APP 直接播放（恢复上次会话并起播）；
          // 关 = 启动不播放（队列/断点就位，等用户点）。
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: IaSpacing.m, vertical: IaSpacing.l),
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: context.ia.hairline))),
            child: Row(
              children: [
                Text('自动播放',
                    style: TextStyle(
                        fontSize: IaType.list, color: context.ia.textHi)),
                const Spacer(),
                WpSwitch(
                  value: ref.watch(autoPlayStartupProvider),
                  onChanged: (v) => unawaited(
                      ref.read(autoPlayStartupProvider.notifier).set(v)),
                ),
              ],
            ),
          ),
          _InfoRow(
              label: '版本',
              value: pkg == null
                  ? '…'
                  : 'v${pkg.version} (${pkg.buildNumber})'),
          _InfoRow(label: '平台', value: kAppPlatform),
          const SizedBox(height: IaSpacing.xl),
          // ── 诊断日志（全 App 唯一出口）：日志开关 + 条数 + 复制/清除 ──
          const _LogBlock(),
          const SizedBox(height: IaSpacing.xl),
        ],
      ),
    );
  }

  static String _localeName(String mode) => switch (mode) {
        LocaleMode.zh => '中文（简体）',
        LocaleMode.en => 'English',
        _ => '跟随系统',
      };

  /// 语言选择（WP 菜单）：跟随系统 / 中文（简体）/ English。
  void _languageMenu(BuildContext context, WidgetRef ref) {
    final cur = ref.read(settingsProvider).locale;
    showWpMenu(context, title: '语言', items: [
      for (final (mode, name) in const [
        (LocaleMode.system, '跟随系统'),
        (LocaleMode.zh, '中文（简体）'),
        (LocaleMode.en, 'English'),
      ])
        (
          mode == cur ? '✓ $name' : name,
          () => ref.read(settingsProvider.notifier).setLocale(mode),
        ),
    ]);
  }
}

/// 关于页信息行（label + value）。
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: IaSpacing.m, vertical: IaSpacing.l),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.ia.hairline))),
      child: Row(
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: IaType.list, color: context.ia.textHi)),
          const Spacer(),
          Text(value,
              style:
                  TextStyle(fontSize: 13.5, color: context.ia.textLow)),
        ],
      ),
    );
  }
}

/// 诊断日志区块（关于页 · 全系统错误与插件日志唯一入口）：
/// 开关控制单个 100MB 循环文件持久化；点击整行进入二级日志页查看、
/// 单条/批量删除、一键导出与一键复制（不再放置复制/清理按钮）。
class _LogBlock extends ConsumerWidget {
  const _LogBlock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trace = ref.watch(traceLogProvider);
    final persist = ref.watch(logPersistProvider);
    final hasError = ref.watch(diagnosticsProvider) != null;
    final p = Theme.of(context).extension<IaPalette>()!;

    return InkWell(
      onTap: () => Navigator.of(context)
          .push(zuneRoute<void>(builder: (_) => const LogPage())),
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: IaSpacing.m, vertical: IaSpacing.l),
        decoration: BoxDecoration(
          border: Border.all(
              color: hasError
                  ? context.ia.error.withValues(alpha: 0.5)
                  : p.accent.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('日志',
                      style: TextStyle(
                          fontSize: IaType.list, color: context.ia.textHi)),
                  const SizedBox(height: IaSpacing.xs),
                  Text(
                    '${trace.entries.length} 条记录 · '
                    '${persist ? '单文件 100MB 循环落盘' : '仅内存记录'}',
                    style: TextStyle(
                        fontSize: 12,
                        color: trace.entries.isEmpty
                            ? context.ia.textLow
                            : p.accent),
                  ),
                ],
              ),
            ),
            WpSwitch(
              value: persist,
              onChanged: (v) => unawaited(
                  ref.read(logPersistProvider.notifier).setEnabled(v)),
            ),
            const SizedBox(width: IaSpacing.s),
            Icon(Icons.chevron_right, size: 16, color: context.ia.textLow),
          ],
        ),
      ),
    );
  }
}
