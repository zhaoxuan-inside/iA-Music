/// 开屏胶片帧：曲库封面（随机取片）+ 内置文案（随机配对，不重复）。
/// 曲库为空 → 单一纯文案帧（胶片黑底照常成立）。
library;

import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';

/// 内置文案（随机展示池）。
const List<String> kSplashTaglines = [
  '让音乐自己说话',
  '黑胶金时代，从此开始',
  '每一次播放，都是一场重映',
  '磁贴会翻面，音乐不会',
  '你的曲库，你的放映厅',
  '先把歌听旧，再把日子过新',
  '随机，是另一种命中注定',
  '黑胶在转，时间在走',
  '听法千万条，心情第一条',
  '封面即电影海报',
  '声学相似，灵魂相近',
  '本片无广告，只有音乐',
];

/// 一帧：封面（可空=纯文案帧）+ 文案 + 帧号。
class SplashFrame {
  const SplashFrame({this.coverPath, required this.tagline, required this.code});
  final String? coverPath;
  final String tagline;
  final String code; // 胶片帧号（01A…）
}

/// 开屏帧装配：封面随机取 3 张（去重），文案随机取 3 条不重复配对；
/// 曲库无封面 → 单帧纯文案。种子随机——每次冷启动都不同。
final splashFramesProvider = FutureProvider<List<SplashFrame>>((ref) async {
  final db = ref.watch(dbProvider);
  final tracks = await db.libraryDao.splashCoverTracks(limit: 30);
  final rng = Random();

  final covers = <String>[];
  final seen = <String>{};
  for (final t in tracks) {
    final c = t.coverPath;
    if (c == null || c.isEmpty || !seen.add(c)) {
      continue;
    }
    covers.add(c);
    if (covers.length >= 3) {
      break;
    }
  }

  final taglines = [...kSplashTaglines]..shuffle(rng);
  final frameCount = covers.isEmpty ? 1 : covers.length;
  return [
    for (var i = 0; i < frameCount; i++)
      SplashFrame(
        coverPath: covers.isEmpty ? null : covers[i],
        tagline: taglines[i % taglines.length],
        code: '${(i + 1).toString().padLeft(2, '0')}A',
      ),
  ];
});
