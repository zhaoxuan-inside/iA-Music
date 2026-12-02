/// 全局磁贴框架：三档尺寸（小 1×1 / 长 2×1 / 大 2×2 unit）+ 双面换面
/// （小片翻转 / 长大片上下滚动，可定住）+ 自定义底色 + **长按 3s 进入
/// 全局编辑模式**（定住开关于右上角 / 四角拖拽逐级改尺寸 / 点磁贴开色板
/// 换底色 / 完成退出）。
///
/// 页面提供 [TileSpec] 列表（双面内容 + 默认形态），[TileWall] 负责贪心
/// 排布（行优先占格，不跳格）、编辑态编排与配置持久化接线。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/design_tokens.dart';
import '../../../state/tile_config.dart';
import '../../motion/wp_motion.dart';

/// 三参信息面构建器升格为四参签名（长/大档差异化数据的桥接）。
Widget? Function(BuildContext, double, Color, TileSize)? _lift(
        Widget? Function(BuildContext, double, Color)? f) =>
    f == null ? null : (ctx, side, onColor, _) => f(ctx, side, onColor);

/// 磁贴规格（页面注册面；faces 按 side 构建以便内容自适应尺寸）。
class TileSpec {
  const TileSpec({
    required this.tileId,
    required this.defaultSize,
    required this.defaultColor,
    this.defaultPinned = false,
    required this.cover,
    this.name,
    this.infoWide,
    this.infoLarge,
    this.onTap,
    this.onLongPress,
  });

  final String tileId;
  final TileSize defaultSize;

  /// 默认底色（被用户自定义色覆盖）。
  final Color defaultColor;

  /// 定住默认（true = 不自动翻转，内容面常显）。
  final bool defaultPinned;

  /// 封面面（恒显的主识别面）；onColor = 底色上的前景色（自定义底色
  /// 黑白皆可读）；size = 当前档位（小/长/大——内容按档位自适应）。
  final Widget? Function(
      BuildContext, double side, Color onColor, TileSize size) cover;

  /// 铭牌面（null = 单面磁贴，不参与翻转，编辑态不显定住钮）。
  final Widget? Function(
      BuildContext, double side, Color onColor, TileSize size)? name;

  /// 长方形档的差异化数据面（缺省回退 [name]）——每个磁贴允许绑定
  /// 三份数据，对应 小正方形/长方形/大正方形 三档要显示的信息。
  final Widget? Function(BuildContext ctx, double side, Color onColor)?
      infoWide;

  /// 大正方形档的差异化数据面（缺省回退 [infoWide] → [name]）。
  final Widget? Function(BuildContext ctx, double side, Color onColor)?
      infoLarge;

  final VoidCallback? onTap;

  /// 页面级短长按菜单（~500ms 触发）。与 3s 编辑长按共存：满 3s 时若菜单
  /// 已被本磁贴打开，框架收掉它再进编辑——两种长按语义不互相吞。
  final VoidCallback? onLongPress;
}

/// 编辑模式下四角拖拽的尺寸步进：累计外向拖距每 56px 一级，**每次事件至
/// 多 ±1 级**（不跳级），一次手势内可连续走两级；两端夹取。
TileSize stepTileSize(TileSize gestureCurrent, TileSize dragStart,
    double outwardDeltaPx) {
  const levelPx = 56.0;
  final target = (dragStart.index +
          (outwardDeltaPx / levelPx).floor())
      .clamp(0, TileSize.values.length - 1);
  if (target > gestureCurrent.index) {
    return TileSize.values[gestureCurrent.index + 1];
  }
  if (target < gestureCurrent.index) {
    return TileSize.values[gestureCurrent.index - 1];
  }
  return gestureCurrent;
}

/// 单磁贴的排布结果（贪心行优先占格，不跳格）。
class TilePlacement {
  const TilePlacement(this.index, this.col, this.row, this.wUnits, this.hUnits);
  final int index;
  final int col;
  final int row;
  final int wUnits;
  final int hUnits;
}

/// 贪心排布（纯函数）：按规格顺序在 columns×∞ 网格里找第一个放得下的
/// 位置——顺序即排版语言，编辑改尺寸后自然回流。
List<TilePlacement> packTiles(List<TileSize> sizes, int columns) {
  final occupied = <int, Set<int>>{}; // row → cols
  bool fits(int row, int col, int w, int h) {
    for (var r = row; r < row + h; r++) {
      for (var c = col; c < col + w; c++) {
        if (c >= columns) {
          return false;
        }
        if (occupied[r]?.contains(c) ?? false) {
          return false;
        }
      }
    }
    return true;
  }

  void occupy(int row, int col, int w, int h) {
    for (var r = row; r < row + h; r++) {
      occupied
          .putIfAbsent(r, () => <int>{})
          .addAll({for (var c = col; c < col + w; c++) c});
    }
  }

  final out = <TilePlacement>[];
  for (final s in sizes) {
    final w = s == TileSize.small ? 1 : 2;
    final h = s == TileSize.large ? 2 : 1;
    var row = 0;
    var placed = false;
    while (!placed) {
      for (var col = 0; col < columns; col++) {
        if (fits(row, col, w, h)) {
          occupy(row, col, w, h);
          out.add(TilePlacement(out.length, col, row, w, h));
          placed = true;
          break;
        }
      }
      if (!placed) {
        row++;
      }
    }
  }
  return out;
}

/// 磁贴墙：全局编辑模式 + 贪心排布 + 每磁贴翻转/定住/底色。
class TileWall extends ConsumerStatefulWidget {
  const TileWall({
    required this.pageId,
    required this.specs,
    this.unitColumns = 2,
    this.spacing = 8,
    super.key,
  });

  final String pageId;
  final List<TileSpec> specs;

  /// 每行 unit 数（小磁贴的横向格数；长=2 格，大=2×2 格）。
  final int unitColumns;
  final double spacing;

  @override
  ConsumerState<TileWall> createState() => _TileWallState();
}

class _TileWallState extends ConsumerState<TileWall> {
  bool _editing = false;

  void _enterEdit() {
    if (!_editing) {
      setState(() => _editing = true);
    }
  }

  Future<void> _patch(String tileId,
      {TileSize? size, int? colorArgb, bool? pinned}) async {
    await setTileConfig(ref,
        pageId: widget.pageId,
        tileId: tileId,
        size: size,
        colorArgb: colorArgb,
        pinned: pinned);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(tileConfigProvider).value ?? const {};
    final pageCfg = config[widget.pageId] ?? const {};

    return LayoutBuilder(builder: (context, box) {
      // 最小 unit 自适应：请求列数在窄屏放不下（unit < 120px）→ 自动降列
      // ——手机上 4 列墙降到 2 列（unit≈174px），内容不再溢出。
      var columns = widget.unitColumns;
      while (columns > 1 &&
          (box.maxWidth - widget.spacing * (columns - 1)) / columns < 120) {
        columns--;
      }
      final unit = (box.maxWidth - widget.spacing * (columns - 1)) / columns;
      final sizes = [
        for (final spec in widget.specs)
          pageCfg[spec.tileId]?.size ?? spec.defaultSize,
      ];
      final placements = packTiles(sizes, columns);
      var maxRow = 0;
      for (final pl in placements) {
        maxRow = math.max(maxRow, pl.row + pl.hUnits);
      }
      final wallHeight =
          maxRow * unit + (maxRow - 1) * widget.spacing;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(bottom: IaSpacing.m),
              child: Row(children: [
                Text('编辑中 · 拖边/角换档 · 点磁贴换底色',
                    style:
                        TextStyle(fontSize: 12.5, color: IaColors.textMid)),
                const Spacer(),
                GestureDetector(
                  onTap: () => setState(() => _editing = false),
                  child: Text('完成',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: IaType.semibold,
                          color: Theme.of(context)
                              .extension<IaPalette>()!
                              .accent)),
                ),
              ]),
            ),
          SizedBox(
            height: wallHeight,
            child: Stack(
              children: [
                for (var i = 0; i < widget.specs.length; i++)
                  Positioned(
                    left: placements[i].col * (unit + widget.spacing),
                    top: placements[i].row * (unit + widget.spacing),
                    child: SizedBox(
                      width: placements[i].wUnits * unit +
                          (placements[i].wUnits - 1) * widget.spacing,
                      height: placements[i].hUnits * unit +
                          (placements[i].hUnits - 1) * widget.spacing,
                      child: _LiveTile(
                        pageId: widget.pageId,
                        index: i,
                        spec: widget.specs[i],
                        size: sizes[i],
                        item: pageCfg[widget.specs[i].tileId],
                        editing: _editing,
                        onEnterEdit: _enterEdit,
                        onPatch: _patch,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    });
  }
}

/// 单磁贴：双面随机翻转（可定住）+ 编辑态角柄/定住钮/色板入口。
class _LiveTile extends ConsumerStatefulWidget {
  const _LiveTile({
    required this.pageId,
    required this.spec,
    required this.index,
    required this.size,
    required this.item,
    required this.editing,
    required this.onEnterEdit,
    required this.onPatch,
  });

  final String pageId;

  /// 翻转错峰槽位（墙内顺序）。
  final int index;
  final TileSpec spec;
  final TileSize size;
  final TileItemConfig? item;
  final bool editing;
  final VoidCallback onEnterEdit;
  final Future<void> Function(String tileId,
      {TileSize? size, int? colorArgb, bool? pinned}) onPatch;

  @override
  ConsumerState<_LiveTile> createState() => _LiveTileState();
}

class _LiveTileState extends ConsumerState<_LiveTile>
    with SingleTickerProviderStateMixin {
  Timer? _editHoldTimer; // 3s 编辑长按（Raw Listener 计，不进竞技场）
  Offset? _holdOrigin;
  bool _menuOpenedInHold = false;

  /// 编辑态轻微抖动（持续小幅摆动，配合同档轻微缩小——iOS 图标编辑
  /// 手感的 WP 化）。只在编辑模式跑，进/出模式启停。
  late final AnimationController _wobble =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  @override
  void didUpdateWidget(_LiveTile old) {
    super.didUpdateWidget(old);
    if (widget.editing != old.editing) {
      widget.editing ? _wobble.repeat() : _wobble.stop();
    }
  }

  @override
  void dispose() {
    _editHoldTimer?.cancel();
    _wobble.dispose();
    super.dispose();
  }

  /// 撤销本轮按守（滚动/拖拽/松手）：编辑计时一并收掉。
  void _abortHold() {
    _editHoldTimer?.cancel();
  }

  Color get _bg {
    final custom = widget.item?.colorArgb;
    if (custom != null) {
      return Color(custom);
    }
    return widget.spec.defaultColor;
  }

  Color get _onBg =>
      _bg.computeLuminance() > 0.5 ? const Color(0xE6000000) : IaColors.onAccent;

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;

    return LayoutBuilder(builder: (context, box) {
      final faceSide = box.maxWidth;
      final cover = KeyedSubtree(
          key: const ValueKey('face-cover'),
          child: Container(
              color: _bg,
              child: spec.cover(context, faceSide, _onBg, widget.size)));
      // 数据面按档位取：小 = name；长 = infoWide ?? name；大 =
      // infoLarge ?? infoWide ?? name——三份数据绑定的取用点。
      final infoBuilder = switch (widget.size) {
        TileSize.large =>
          _lift(spec.infoLarge) ?? _lift(spec.infoWide) ?? spec.name,
        TileSize.wide => _lift(spec.infoWide) ?? spec.name,
        TileSize.small => spec.name,
      };
      final nameFace = infoBuilder == null
          ? null
          : KeyedSubtree(
              key: const ValueKey('face-name'),
              child: Container(
                  color: _bg,
                  child: infoBuilder(
                      context, faceSide, _onBg, widget.size)));
      // 换面动效按档位分型：小磁贴绕纵轴翻转（WP8 live tile 招牌）；
      // 长/大磁贴**不翻转**——大块面翻转透视过烈，改上下滚动换面
      // （SlideTile，节奏同翻转）。定住/编辑态/单面磁贴恒显封面面。
      final canSwap = nameFace != null &&
          !(widget.item?.pinned ?? spec.defaultPinned) &&
          !widget.editing;
      final Widget body;
      if (!canSwap) {
        body = cover;
      } else if (widget.size == TileSize.small) {
        body = FlipTile(
          index: widget.index,
          back: nameFace,
          child: cover,
        );
      } else {
        body = SlideTile(
          index: widget.index,
          back: nameFace,
          child: cover,
        );
      }

      // 编辑态：磁贴轻微缩小 + 持续小幅抖动；手柄全部隐形（四点 +
      // 左/右/下三边），拖拽逐级三档互转。
      final content = widget.editing
          ? AnimatedBuilder(
              animation: _wobble,
              builder: (_, child) {
                final angle =
                    math.sin(_wobble.value * 2 * math.pi) * 0.011; // ≈±0.6°
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..rotateZ(angle)
                    ..scaleByDouble(0.96, 0.96, 1.0, 1.0),
                  child: child,
                );
              },
              child: body,
            )
          : body;

      // 编辑态：隐形手柄 + 右上定住钮 + 点按开色板；常态：长按 3s 进编辑 + onTap
      return Stack(
        children: [
          Positioned.fill(
            // 3s 持守计时走 Raw Listener（不进手势竞技场）：短长按菜单
            // （~500ms，页面级）与编辑长按（3s）互不吞——满 3s 时若菜单
            // 已被本磁贴打开，先收掉它再进编辑。
            child: Listener(
              onPointerDown: (d) {
                _holdOrigin = d.position;
                _menuOpenedInHold = false;
                _editHoldTimer?.cancel();
                _editHoldTimer = Timer(const Duration(seconds: 3), () {
                  if (!mounted) {
                    return;
                  }
                  if (_menuOpenedInHold && context.mounted) {
                    Navigator.of(context).pop();
                  }
                  widget.onEnterEdit();
                });
              },
              onPointerMove: (d) {
                if (_holdOrigin != null &&
                    (d.position - _holdOrigin!).distance > 24) {
                  _abortHold(); // 滚动/拖拽撤销编辑长按
                }
              },
              onPointerUp: (_) => _abortHold(),
              onPointerCancel: (_) => _abortHold(),
              child: InkWell(
                key: ValueKey('${widget.pageId}-tile-${spec.tileId}'),
                onTap: widget.editing
                    ? () => _openColorSheet(context)
                    : spec.onTap,
                onLongPress: widget.editing || spec.onLongPress == null
                    ? null
                    : () {
                        _menuOpenedInHold = true;
                        spec.onLongPress!();
                      },
                child: content,
              ),
            ),
          ),
          if (widget.editing) ...[
            // 右上角：定住开关（定住 = 不自动随机翻转；单面磁贴无翻转可定）
            if (spec.name != null)
            Positioned(
              right: 4,
              top: 4,
              child: GestureDetector(
                onTap: () => widget.onPatch(spec.tileId,
                    pinned: !(widget.item?.pinned ??
                        spec.defaultPinned)),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Icon(
                    (widget.item?.pinned ?? spec.defaultPinned)
                        ? Icons.push_pin
                        : Icons.push_pin_outlined,
                    size: 17,
                    color: (widget.item?.pinned ?? spec.defaultPinned)
                        ? Theme.of(context).extension<IaPalette>()!.accent
                        : Colors.white,
                  ),
                ),
              ),
            ),
            // 隐形换档手柄：四个点（角）+ 左/右/下三个边——外拖升档、
            // 内拖降档，三档互转不跳级；全部无可见标记。
            Positioned(
                left: 0, top: 0, bottom: 0, width: 22,
                child: _ResizeHandle(grip: _Grip.leftEdge,
                    onStartSize: widget.size,
                    onStep: (n) => widget.onPatch(spec.tileId, size: n))),
            Positioned(
                right: 0, top: 0, bottom: 0, width: 22,
                child: _ResizeHandle(grip: _Grip.rightEdge,
                    onStartSize: widget.size,
                    onStep: (n) => widget.onPatch(spec.tileId, size: n))),
            Positioned(
                left: 0, right: 0, bottom: 0, height: 22,
                child: _ResizeHandle(grip: _Grip.bottomEdge,
                    onStartSize: widget.size,
                    onStep: (n) => widget.onPatch(spec.tileId, size: n))),
            for (final corner in _Grip.values.where((g) => g.isCorner))
              Positioned(
                left: corner == _Grip.cornerTL || corner == _Grip.cornerBL
                    ? 0
                    : null,
                right: corner == _Grip.cornerTR || corner == _Grip.cornerBR
                    ? 0
                    : null,
                top: corner == _Grip.cornerTL || corner == _Grip.cornerTR
                    ? 0
                    : null,
                bottom: corner == _Grip.cornerBL || corner == _Grip.cornerBR
                    ? 0
                    : null,
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: _ResizeHandle(
                      grip: corner,
                      onStartSize: widget.size,
                      onStep: (next) =>
                          widget.onPatch(spec.tileId, size: next)),
                ),
              ),
          ],
        ],
      );
    });
  }

  /// 编辑态点磁贴 → 底色色板（跟随主题 + WP 色板 + 黑白）。
  void _openColorSheet(BuildContext context) {
    final options = <(String, int?)>[
      ('跟随主题', null),
      for (final w in kWpPalette) (w.name, w.value.toARGB32()),
      ('黑', 0xFF000000),
      ('白', 0xFFFFFFFF),
    ];
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(IaSpacing.l),
              child: Text('磁贴底色 · ${widget.spec.tileId}',
                  style: TextStyle(
                      fontSize: IaType.menu,
                      fontWeight: IaType.light,
                      color: IaColors.textHi)),
            ),
            Wrap(
              spacing: IaSpacing.m,
              runSpacing: IaSpacing.m,
              children: [
                for (final (label, argb) in options)
                  GestureDetector(
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      widget.onPatch(widget.spec.tileId, colorArgb: argb);
                    },
                    child: Column(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: argb == null
                                ? Theme.of(sheetCtx)
                                    .extension<IaPalette>()!
                                    .accent
                                : Color(argb),
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: IaColors.hairlineStrong),
                          ),
                          alignment: Alignment.center,
                          child: Icon(Icons.check,
                              size: 18, color: IaColors.onAccent),
                        ),
                        const SizedBox(height: IaSpacing.xs),
                        Text(label,
                            style: TextStyle(
                                fontSize: 10.5, color: IaColors.textLow)),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: IaSpacing.xl),
          ],
        ),
      ),
    );
  }
}

/// 隐形换档手柄的落点：四个点（角）+ 左/右/下三个边（顶边留给页面滚动）。
enum _Grip {
  cornerTL,
  cornerTR,
  cornerBL,
  cornerBR,
  leftEdge,
  rightEdge,
  bottomEdge;

  bool get isCorner =>
      this == _Grip.cornerTL ||
      this == _Grip.cornerTR ||
      this == _Grip.cornerBL ||
      this == _Grip.cornerBR;
}

/// 隐形换档手柄：外向拖距累计 → stepTileSize 逐级步进（每次事件至多
/// ±1 级，一次手势可连续走两级；两端夹取）——小 ↔ 长 ↔ 大互转。
/// 全部无可见标记；角柄投影取双向外向分量，边柄只看边向外法向。
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle(
      {required this.grip, required this.onStartSize, required this.onStep});

  final _Grip grip;
  final TileSize onStartSize;
  final void Function(TileSize next) onStep;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  late TileSize _current = widget.onStartSize;
  double _outward = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanUpdate: (d) {
        final dx = d.delta.dx;
        final dy = d.delta.dy;
        final outward = switch (widget.grip) {
          _Grip.cornerBR => dx + dy,
          _Grip.cornerTL => -dx - dy,
          _Grip.cornerTR => dx - dy,
          _Grip.cornerBL => -dx + dy,
          _Grip.rightEdge => dx,
          _Grip.leftEdge => -dx,
          _Grip.bottomEdge => dy,
        };
        _outward += outward > 0 ? outward : outward * 0.5; // 内缩灵敏度减半
        final next = stepTileSize(_current, widget.onStartSize, _outward);
        if (next != _current) {
          setState(() => _current = next);
          widget.onStep(next);
        }
      },
      onPanEnd: (_) {
        _outward = 0;
        _current = widget.onStartSize; // 手势结束回起点（配置已是新尺寸）
      },
      child: const SizedBox.expand(),
    );
  }
}
