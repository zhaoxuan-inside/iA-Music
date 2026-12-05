/// Hub 全景壳：水平 PageView 六屏（负一屏听法 ← 屏1 在播 → … → 设置）+
/// 迷你条吸底 + NP 展开。
///
/// 屏宽自适应：viewportFraction = 1.0，每屏吃满屏宽（内容再吃曲面安全区）；
/// 迷你条/字母轨按安全区偏移。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui-base/theme/design_tokens.dart';
import '../../ui-service/library/songs_page.dart';
import '../../ui-service/listen/listen_page.dart';
import '../../ui-service/play/mini_player.dart';
import '../../ui-service/play/now_playing/now_playing_page.dart';
import '../../ui-service/played/played_page.dart';
import '../../ui-service/playing/playing_page.dart';
import '../../ui-service/playlists/playlists_page.dart';
import '../../ui-service/settings/settings_page.dart';
import 'panorama_backdrop.dart';

/// Hub 六屏。
enum HubScreen {
  listen, // 负一屏 听法
  playing, // 屏1 正在播放（初始屏）
  songs, // 屏2 曲库（歌曲列表）
  played, // 屏3 常听与历史
  playlists, // 屏4 歌单
  settings, // 屏末 设置
}

class HubShell extends ConsumerStatefulWidget {
  const HubShell({super.key});

  @override
  ConsumerState<HubShell> createState() => _HubShellState();
}

class _HubShellState extends ConsumerState<HubShell> {
  late final PageController _pc = PageController(
      initialPage: HubScreen.playing.index, viewportFraction: 1.0);

  /// 背景巨字与 HubScreen 一一对应。
  static const _titles = [
    '听法',
    '音乐',
    '曲库',
    '常听',
    '歌单',
    '设置',
  ];

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: Stack(
        children: [
          // 背景永远是纯黑画布，不随歌曲/封面变化；巨字水印提供全景层次。
          Positioned.fill(
            child: PanoramaBackdrop(controller: _pc, titles: _titles),
          ),
          PageView(
            controller: _pc,
            children: const [
              ListenPage(),
              PlayingPage(),
              SongsPage(),
              PlayedPage(),
              PlaylistsPage(),
              SettingsPage(),
            ],
          ),
          // 迷你条（有当前曲目才出现；曲面屏安全区已含在内）
          MiniPlayer(onOpen: _openNowPlaying),
        ],
      ),
    );
  }

  void _openNowPlaying() => openNowPlaying(context);
}

