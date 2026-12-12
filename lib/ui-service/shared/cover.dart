/// 封面组件：文件命中用真图；未决议用纯色 + 字符 logo（按曲目 id 确定性取色）。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../abstract/models/track.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../../ui-base/widgets/tile/live_tile.dart';
import 'media_state.dart';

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

  /// 纯饱和色 + 首字符/矢量图标兜底封面：按 id 从 WP 色板确定性取色；
  /// 歌名首字符为中英文或数字时展示首字符，否则使用矢量音符图标（禁用 Unicode/Emoji）。
  Widget _fallback(int id, double size) {
    final bg = tileFaceColor(kWpPalette[id.abs() % kWpPalette.length].value);
    final on = tileFaceOnColor(bg);
    final trimmed = track.title.trim();
    final firstChar = trimmed.isNotEmpty ? trimmed.characters.first : null;
    final sym = (firstChar != null &&
            RegExp(r'^[A-Za-z0-9\u4e00-\u9fff]$').hasMatch(firstChar))
        ? firstChar.toUpperCase()
        : null;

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
            child: sym != null
                ? Text(
                    sym,
                    style: TextStyle(
                      fontSize: s * 0.46,
                      height: 1,
                      fontWeight: FontWeight.w300,
                      color: on,
                    ),
                  )
                : Icon(Icons.music_note_outlined, size: s * 0.48, color: on),
          );
        }
        return ClipRect(
          child: Container(
            color: bg,
            child: Stack(
              children: [
                if (sym != null)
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
                  child: sym != null
                      ? Text(
                          sym,
                          style: TextStyle(
                            fontSize: (s * 0.34).clamp(28.0, 52.0),
                            height: 1,
                            fontWeight: FontWeight.w300,
                            color: on,
                          ),
                        )
                      : Icon(Icons.music_note_outlined,
                          size: (s * 0.34).clamp(28.0, 52.0), color: on),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }
}
