/// 封面组件：文件命中用真图；未决议用纯色 + 字符 logo（按曲目 id 确定性取色）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/design_tokens.dart';
import '../../../domain/entities/track.dart';
import '../../../state/media_providers.dart';
import '../kit/live_tile.dart';

class CoverArt extends ConsumerWidget {
  const CoverArt({required this.track, this.size = IaSpacing.coverSmall, super.key});

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file =
        ref.watch(coverProvider((track.id, track.coverPath))).value;
    // 存在性交给 errorBuilder 兜底；build 里不做磁盘 stat。
    if (file != null) {
      return Image.file(file,
          width: size.isFinite ? size : null,
          height: size.isFinite ? size : null,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          // 缩略图按目标尺寸×DPR 降采样解码——整幅原图解码是列表卡顿主源。
          cacheWidth: size.isFinite
              ? (size * MediaQuery.devicePixelRatioOf(context))
                  .round()
                  .clamp(16, 2048)
              : null,
          errorBuilder: (_, _, _) => _fallback(track.id, size));
    }
    return _fallback(track.id, size);
  }

  /// 纯饱和色 + 首字符兜底封面：按 id 从 WP 色板确定性取色；无封面时取
  /// 歌名首字符（空标题回退 `♪`），小尺寸居中，中/大尺寸左上 + 右下 0.28 出血水印。
  Widget _fallback(int id, double size) {
    final bg = tileFaceColor(kWpPalette[id.abs() % kWpPalette.length].value);
    final on = tileFaceOnColor(bg);
    final trimmed = track.title.trim();
    final sym =
        trimmed.isNotEmpty ? trimmed.characters.first.toUpperCase() : '♪';

    return SizedBox(
      width: size.isFinite ? size : null,
      height: size.isFinite ? size : null,
      child: LayoutBuilder(builder: (context, box) {
        final s = size.isFinite
            ? size
            : math.min(
                box.maxWidth.isFinite ? box.maxWidth : 120.0,
                box.maxHeight.isFinite ? box.maxHeight : 120.0,
              );
        if (s < 72) {
          return Container(
            color: bg,
            alignment: Alignment.center,
            child: Text(
              sym,
              style: TextStyle(
                fontSize: s * 0.46,
                height: 1,
                fontWeight: FontWeight.w300,
                color: on,
              ),
            ),
          );
        }
        return ClipRect(
          child: Container(
            color: bg,
            child: Stack(
              children: [
                Positioned(
                  right: -s * 0.08,
                  bottom: -s * 0.08,
                  child: Text(
                    sym,
                    style: TextStyle(
                      fontSize: s * 0.62,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: on.withValues(alpha: 0.28),
                    ),
                  ),
                ),
                Positioned(
                  left: s * 0.10,
                  top: s * 0.16,
                  child: Text(
                    sym,
                    style: TextStyle(
                      fontSize: (s * 0.34).clamp(28.0, 52.0),
                      height: 1,
                      fontWeight: FontWeight.w300,
                      color: on,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}
