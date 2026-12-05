/// 磁贴框架纯函数测试：形状带映射 + 自由格点贪心排布（锚点优先）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ia_music/ui-base/theme/design_tokens.dart';
import 'package:ia_music/ui-service/shared/tile_config.dart';
import 'package:ia_music/ui-base/widgets/tile/live_tile.dart';
import 'package:ia_music/ui-service/shared/tile_wall_connected.dart';

void main() {
  group('bandOf（形状带映射：数据面取用依据）', () {
    test('1×1=小；横≥2=宽；纵≥2=竖；横纵≥2=大', () {
      expect(bandOf(1, 1), TileBand.small);
      expect(bandOf(2, 1), TileBand.wide);
      expect(bandOf(3, 1), TileBand.wide);
      expect(bandOf(2, 2), TileBand.large);
      expect(bandOf(3, 2), TileBand.large);
      expect(bandOf(1, 2), TileBand.tall, reason: '纵向长条按竖带取内容');
      expect(bandOf(1, 3), TileBand.tall);
    });
  });

  group('packTiles（自由格点贪心排布）', () {
    test('混排：行优先占格不跳格（行优先回填首个空格）', () {
      final pl = packTiles([
        const TileShape('a', 1, 1, null, null),
        const TileShape('b', 2, 1, null, null),
        const TileShape('c', 2, 2, null, null),
        const TileShape('d', 1, 1, null, null),
      ], 2);
      // a@r0c0；b 需 2 列 → 换行占 r1 整行；c 2×2 → r2-r3；
      // d → r0c1（上方空格回填）
      expect((pl[0].y, pl[0].x), (0, 0));
      expect((pl[1].y, pl[1].x), (1, 0));
      expect((pl[2].y, pl[2].x), (2, 0));
      expect((pl[3].y, pl[3].x), (0, 1), reason: '行优先回填首个空格');
    });

    test('宽度溢出换行', () {
      final pl = packTiles([
        for (var i = 0; i < 3; i++) TileShape('t$i', 2, 1, null, null),
      ], 2);
      expect([for (final p in pl) p.y], [0, 1, 2], reason: '每个长条独占一行');
    });

    test('锚点优先：有效锚点直落（受重力上浮紧致）；无效锚点回退首排贪心', () {
      final pl = packTiles([
        const TileShape('a', 2, 2, 1, 1), // 锚点 (1,1) 上方空 → 重力上浮至 (1,0)
        const TileShape('b', 1, 1, null, null),
        const TileShape('c', 2, 2, 1, 0), // 锚点已被 a 占 → 贪心
      ], 3);
      expect((pl[0].y, pl[0].x), (0, 1), reason: '重力上浮消除悬空');
      expect((pl[1].y, pl[1].x), (0, 0));
      expect(pl[2].y >= 1, isTrue, reason: '与 a 冲突 → 找到首个空位');
      // 占格互斥校验：无任何两块共用格
      final occ = <String>{};
      for (final p in pl) {
        for (var r = p.y; r < p.y + p.h; r++) {
          for (var c = p.x; c < p.x + p.w; c++) {
            expect(occ.add('$r,$c'), isTrue, reason: '禁重叠');
          }
        }
      }
    });

    test('重力上浮：上方空出整行时下方锚点磁贴自动上移', () {
      final pl = packTiles([
        const TileShape('top', 2, 1, 0, 0),
        const TileShape('below', 2, 1, 0, 3), // 锚点 y=3，中间 y=1,2 全空
      ], 2);
      expect((pl[0].y, pl[0].x), (0, 0));
      expect((pl[1].y, pl[1].x), (1, 0), reason: '消除中间空行，紧致上浮到 y=1');
    });

    test('越界锚点回退（负坐标/超列）', () {
      final pl = packTiles([
        const TileShape('a', 2, 1, -1, 0), // 负 x → 无效
        const TileShape('b', 1, 1, 0, 0),
      ], 2);
      expect((pl[0].x, pl[0].y), (0, 0), reason: '无效锚点 → 首排贪心');
      expect((pl[1].x, pl[1].y), (0, 1), reason: 'a 占满 r0 整行 → b 换行');
    });
  });

  group('TileCoverFace（1.0.5 纯饱和色 + 语义字符 logo 封面）', () {
    testWidgets('纯饱和色底 + 左上语义字符 logo + 右下角 0.28 水印 + 左下标题，无渐变',
        (tester) async {
      IaColors.apply(IaBrightness.dark);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 180,
              height: 180,
              child: TileCoverFace(
                title: '深夜歌单',
                color: Color(0xFF1BA1E2),
                logo: '☾',
                kicker: 'PLAYLIST',
              ),
            ),
          ),
        ),
      );
      expect(find.text('PLAYLIST'), findsOneWidget);
      expect(find.text('深夜歌单'), findsOneWidget);
      // 语义字符 logo（左上）+ 出血水印（右下）均显示「☾」
      expect(find.text('☾'), findsNWidgets(2));
      // 确认纯色底而非 LinearGradient
      final containers = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.decoration is BoxDecoration);
      for (final c in containers) {
        expect((c.decoration as BoxDecoration).gradient, isNull);
      }
    });
  });
}
