/// 全局磁贴框架纯函数：尺寸步进（不跳级）与贪心排布占格。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/state/tile_config.dart';
import 'package:ia_music/ui/components/kit/live_tile.dart';

void main() {
  group('stepTileSize（拖拽逐级步进）', () {
    test('一次手势连续两级：small → wide → large（不跳级）', () {
      var cur = TileSize.small;
      cur = stepTileSize(cur, TileSize.small, 60); // 越过一级阈值 → wide
      expect(cur, TileSize.wide);
      cur = stepTileSize(cur, TileSize.small, 120); // 目标 large → 到 large
      expect(cur, TileSize.large);
    });

    test('不足一级阈值不动；两端夹取', () {
      expect(stepTileSize(TileSize.small, TileSize.small, 55),
          TileSize.small, reason: '55px < 56px 阈值');
      expect(stepTileSize(TileSize.large, TileSize.large, 120),
          TileSize.large, reason: '顶端夹取');
      expect(stepTileSize(TileSize.small, TileSize.small, -120),
          TileSize.small, reason: '底端夹取');
    });

    test('反向逐级回缩', () {
      var cur = TileSize.large;
      cur = stepTileSize(cur, TileSize.small, -60);
      expect(cur, TileSize.wide);
      cur = stepTileSize(cur, TileSize.small, -120);
      expect(cur, TileSize.small);
    });
  });

  group('packTiles（贪心占格）', () {
    test('小/长/大混排：2 列网格行优先占格不跳格', () {
      final pl = packTiles(
          [TileSize.small, TileSize.wide, TileSize.large, TileSize.small], 2);
      // small@r0c0；wide 需 2 列 → 换行占 r1 整行；large 2×2 → r2-r3；
      // 尾部 small → r0c1（上方空格回填）
      expect((pl[0].row, pl[0].col), (0, 0));
      expect((pl[1].row, pl[1].col), (1, 0));
      expect((pl[2].row, pl[2].col), (2, 0));
      expect((pl[3].row, pl[3].col), (0, 1), reason: '行优先回填首个空格');
    });

    test('宽度溢出换行', () {
      final pl = packTiles([TileSize.wide, TileSize.wide, TileSize.wide], 2);
      expect([for (final p in pl) p.row], [0, 1, 2], reason: '每个 wide 独占一行');
    });
  });
}
