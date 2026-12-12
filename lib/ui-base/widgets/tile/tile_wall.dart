/// 磁贴墙容器、编辑手势与换面动效（ui-base/widgets/tile）。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../theme/design_tokens.dart';
import 'tile_face.dart';
import 'tile_layout.dart';
import 'tile_types.dart';

/// 编辑拖拽的**立即受理**识别器：pointer-down 即赢手势竞技场——磁贴
/// 缩放/换位/删除/色板全由磁贴状态层按区域路由（与 HTML demo 的 DOM
/// 命中同构）。页面 ListView 的纵向滚动 18px 滑距即受理，普通拖拽
/// 上滑会被滚走，此识别器从根上杜绝。全局坐标透传，局部换算在状态层。
class _EagerDragGestureRecognizer extends OneSequenceGestureRecognizer {
  _EagerDragGestureRecognizer({
    required Object debugOwner,
    required this.onDown,
    required this.onUpdate,
    required this.onUp,
    required this.onCancel,
    this.canAccept,
  }) : super(debugOwner: debugOwner);

  final bool Function(PointerDownEvent down)? canAccept;
  final void Function(PointerDownEvent down) onDown;
  final void Function(DragUpdateDetails d) onUpdate;
  final void Function(Offset global, bool moved) onUp;
  final VoidCallback onCancel;

  Offset? _global;
  bool _moved = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (canAccept != null && !canAccept!(event)) {
      resolve(GestureDisposition.rejected);
      return;
    }
    startTrackingPointer(event.pointer, event.transform);
    _global = event.position;
    _moved = false;
    onDown(event);
    resolve(GestureDisposition.accepted); // 立即受理：滚动抢不走
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _global != null) {
      final d = event.position - _global!;
      _global = event.position;
      if (d.distance > 6) {
        _moved = true;
      }
      onUpdate(DragUpdateDetails(delta: d, globalPosition: event.position));
    } else if (event is PointerUpEvent) {
      final g = _global ?? event.position;
      _global = null;
      stopTrackingPointer(event.pointer);
      onUp(g, _moved);
    } else if (event is PointerCancelEvent) {
      _global = null;
      stopTrackingPointer(event.pointer);
      onCancel();
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'eager drag (tile edit)';
}

/// 纯磁贴墙（ui-base 层，零状态持久化依赖；配置与回调由上层注入）。
class PureTileWall extends StatefulWidget {
  const PureTileWall({
    required this.pageId,
    required this.specs,
    this.pageConfig = const {},
    this.onGeometryCommit,
    this.onColorChanged,
    this.spacing = 8,
    this.unitColumns = 2,
    this.editable = true,
    super.key,
  });

  final String pageId;
  final List<TileSpec> specs;
  final Map<String, TileItemConfig> pageConfig;
  final Future<void> Function(
    String tileId, {
    int? w,
    int? h,
    int? x,
    int? y,
  })? onGeometryCommit;
  final Future<void> Function(String tileId, int? argb)? onColorChanged;

  /// 间距。
  final double spacing;

  /// unit 列数（**面积不变式**：2 列网格——两小占满一行、2 小=1 长、
  /// 2 长=1 大；垂直长条 1×2 为第四形态）。
  final int unitColumns;

  /// 是否允许长按 3s 进入编辑模式（默认 true；false 时保留统一样式与轮转动效，禁用编辑交互）。
  final bool editable;

  @override
  State<PureTileWall> createState() => _PureTileWallState();
}

class _PureTileWallState extends State<PureTileWall> {
  bool _editing = false;

  /// 拖拽中的几何草稿（同步生效不等待落盘——跟手；松手一次性落 v2）。
  final Map<String, TileItemConfig> _draft = {};

  /// 落盘串行链（并发 patch 读旧快照会互相覆盖）。
  Future<void> _writeChain = Future.value();

  /// 当前被拖拽的磁贴（像素偏移走 ValueNotifier + GPU Transform，不触发全墙重排）。
  String? _dragTileId;
  Offset? _dragStartPos;
  final ValueNotifier<Offset> _dragPixelDelta = ValueNotifier<Offset>(Offset.zero);

  /// 墙级边缘容差拖拽状态（接住落在磁贴外缘 spacing 缝隙里的缩放手势）。
  final GlobalKey _stackKey = GlobalKey();
  String? _slopTileId;
  String? _slopGrip;
  TileItemConfig? _slopStart;
  Offset _slopDelta = Offset.zero;
  List<TilePlacement> _lastPlacements = const [];
  int _lastColumns = 2;
  double _lastUnit = 100;
  Map<String, TileItemConfig> _lastPageCfg = const {};

  @override
  void dispose() {
    _dragPixelDelta.dispose();
    super.dispose();
  }

  ({String tileId, String grip, TileItemConfig start})? _hitEdgeSlop(
      Offset global) {
    final box = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      return null;
    }
    final local = box.globalToLocal(global);
    final step = _lastUnit + widget.spacing;
    const slop = 14.0;
    for (var i = 0; i < _lastPlacements.length; i++) {
      final pl = _lastPlacements[i];
      final left = pl.x * step;
      final top = pl.y * step;
      final width = pl.w * _lastUnit + (pl.w - 1) * widget.spacing;
      final height = pl.h * _lastUnit + (pl.h - 1) * widget.spacing;
      final rect = Rect.fromLTWH(left, top, width, height);
      if (rect.contains(local) || !rect.inflate(slop).contains(local)) {
        continue;
      }
      final dxLeft = local.dx - rect.left;
      final dxRight = local.dx - rect.right;
      final dyTop = local.dy - rect.top;
      final dyBottom = local.dy - rect.bottom;
      String? grip;
      if (dyBottom >= 0 && dyBottom <= slop) {
        grip = 'bottomEdge';
      } else if (dyTop <= 0 && dyTop >= -slop) {
        grip = 'topEdge';
      } else if (dxRight >= 0 && dxRight <= slop) {
        grip = 'rightEdge';
      } else if (dxLeft <= 0 && dxLeft >= -slop) {
        grip = 'leftEdge';
      }
      if (grip == null) {
        continue;
      }
      final cfg = _draft[pl.tileId] ?? _lastPageCfg[pl.tileId];
      return (
        tileId: pl.tileId,
        grip: grip,
        start: TileItemConfig(
          w: pl.w,
          h: pl.h,
          x: pl.x,
          y: pl.y,
          colorArgb: cfg?.colorArgb,
        ),
      );
    }
    return null;
  }

  void _enterEdit() {
    if (!_editing) {
      setState(() => _editing = true);
    }
  }

  void _exitEdit() {
    if (_editing) {
      setState(() => _editing = false);
    }
  }

  void _draftGeometry(String tileId, TileItemConfig g) {
    final cur = _draft[tileId];
    if (cur == null ||
        cur.w != g.w ||
        cur.h != g.h ||
        cur.x != g.x ||
        cur.y != g.y) {
      setState(() => _draft[tileId] = g);
    }
  }

  void _commitGeometry(String tileId) {
    final g = _draft[tileId];
    final commit = widget.onGeometryCommit;
    if (g == null || commit == null) {
      return;
    }
    _writeChain = _writeChain.then((_) async {
      await commit(
        tileId,
        w: g.w,
        h: g.h,
        x: g.x,
        y: g.y,
      );
    });
  }

  void _patchColor(String tileId, int? argb) {
    final onColor = widget.onColorChanged;
    if (onColor == null) {
      return;
    }
    _writeChain = _writeChain.then((_) async {
      await onColor(tileId, argb);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pageCfg = widget.pageConfig;
    // 落盘已追平的草稿剪除（此后回退页面默认时不再被旧草稿遮蔽）。
    _draft.removeWhere((id, g) {
      final c = pageCfg[id];
      return c != null &&
          c.w == g.w &&
          c.h == g.h &&
          c.x == g.x &&
          c.y == g.y;
    });

    return LayoutBuilder(builder: (context, box) {
      // 面积不变式：2 列网格（两小占满一行；2 小=1 长；2 长=1 大）。
      final columns = widget.unitColumns.clamp(2, 4);
      final unit = (box.maxWidth - widget.spacing * (columns - 1)) / columns;

      TileItemConfig geomOf(TileSpec s) =>
          _draft[s.tileId] ?? pageCfg[s.tileId] ?? const TileItemConfig();

      final shapes = [
        for (final s in widget.specs)
          TileShape(
            s.tileId,
            geomOf(s).w ?? s.defaultW,
            geomOf(s).h ?? s.defaultH,
            geomOf(s).x,
            geomOf(s).y,
          ),
      ];
      final placements =
          packTiles(shapes, columns, priorityTileId: _dragTileId);
      _lastPlacements = placements;
      _lastColumns = columns;
      _lastUnit = unit;
      _lastPageCfg = pageCfg;
      var maxRow = 0;
      for (final pl in placements) {
        maxRow = math.max(maxRow, pl.y + pl.h);
      }
      final wallHeight = maxRow * unit + (maxRow - 1) * widget.spacing;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_editing)
            Padding(
              padding: const EdgeInsets.only(bottom: IaSpacing.m),
              child: Row(children: [
                Expanded(
                  child: Text(
                      '编辑模式',
                      style: TextStyle(
                          fontSize: 12.5, color: context.ia.textMid)),
                ),
                GestureDetector(
                  onTap: _exitEdit,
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
            height: math.max(wallHeight, 0),
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: _editing
                  ? {
                      _EagerDragGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                              _EagerDragGestureRecognizer>(
                        () => _EagerDragGestureRecognizer(
                          debugOwner: 'wall:${widget.pageId}',
                          canAccept: (down) {
                            final hit = _hitEdgeSlop(down.position);
                            if (hit == null) {
                              return false;
                            }
                            _slopTileId = hit.tileId;
                            _slopGrip = hit.grip;
                            _slopStart = hit.start;
                            _slopDelta = Offset.zero;
                            return true;
                          },
                          onDown: (_) {},
                          onUpdate: (d) {
                            final id = _slopTileId;
                            final grip = _slopGrip;
                            final start = _slopStart;
                            if (id == null || grip == null || start == null) {
                              return;
                            }
                            _slopDelta += d.delta;
                            final next = resizeFromGrip(
                              start: start,
                              grip: grip,
                              dx: _slopDelta.dx,
                              dy: _slopDelta.dy,
                              unit: _lastUnit,
                              columns: _lastColumns,
                            );
                            if (next.w != start.w ||
                                next.h != start.h ||
                                next.x != start.x ||
                                next.y != start.y) {
                              _draftGeometry(id, next);
                            }
                          },
                          onUp: (_, _) {
                            final id = _slopTileId;
                            _slopTileId = null;
                            _slopGrip = null;
                            _slopStart = null;
                            _slopDelta = Offset.zero;
                            if (id != null) {
                              _commitGeometry(id);
                            }
                          },
                          onCancel: () {
                            _slopTileId = null;
                            _slopGrip = null;
                            _slopStart = null;
                            _slopDelta = Offset.zero;
                          },
                        ),
                        (_) {},
                      ),
                    }
                  : const {},
              child: GestureDetector(
                // 点空白退出编辑（translucent：空白区命中本层，磁贴自吞）
                onTap: _editing ? _exitEdit : null,
                behavior: HitTestBehavior.translucent,
                child: Stack(
                  key: _stackKey,
                  children: [
                  for (var i = 0; i < widget.specs.length; i++)
                    if (widget.specs[i].tileId != _dragTileId)
                      _buildTile(
                        context,
                        i,
                        placements.firstWhere(
                            (p) => p.tileId == widget.specs[i].tileId),
                        geomOf(widget.specs[i]),
                        bandOf(
                          placements
                              .firstWhere(
                                  (p) => p.tileId == widget.specs[i].tileId)
                              .w,
                          placements
                              .firstWhere(
                                  (p) => p.tileId == widget.specs[i].tileId)
                              .h,
                        ),
                        columns,
                        unit,
                      ),
                  for (var i = 0; i < widget.specs.length; i++)
                    if (widget.specs[i].tileId == _dragTileId)
                      _buildTile(
                        context,
                        i,
                        placements.firstWhere(
                            (p) => p.tileId == widget.specs[i].tileId),
                        geomOf(widget.specs[i]),
                        bandOf(
                          placements
                              .firstWhere(
                                  (p) => p.tileId == widget.specs[i].tileId)
                              .w,
                          placements
                              .firstWhere(
                                  (p) => p.tileId == widget.specs[i].tileId)
                              .h,
                        ),
                        columns,
                        unit,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget _buildTile(BuildContext context, int i, TilePlacement pl,
      TileItemConfig geom, TileBand band, int columns, double unit) {
    final spec = widget.specs[i];
    final isDragging = _dragTileId == spec.tileId;
    final step = unit + widget.spacing;
    final left = isDragging && _dragStartPos != null
        ? _dragStartPos!.dx
        : pl.x * step;
    final top = isDragging && _dragStartPos != null
        ? _dragStartPos!.dy
        : pl.y * step;
    final tileChild = RepaintBoundary(
      child: _LiveTile(
        pageId: widget.pageId,
        index: i,
        spec: spec,
        band: band,
        // 已解析几何（缺省回填 spec 默认）——拖拽步进以实态为基
        geom: TileItemConfig(
            w: pl.w,
            h: pl.h,
            x: pl.x,
            y: pl.y,
            colorArgb: geom.colorArgb),
        columns: columns,
        unit: unit,
        spacing: widget.spacing,
        editable: widget.editable,
        editing: widget.editable && _editing,
        onEnterEdit: _enterEdit,
        onGeometryDraft: (g) => _draftGeometry(spec.tileId, g),
        onGeometryCommit: () => _commitGeometry(spec.tileId),
        onDragActive: (active) {
          setState(() {
            if (active) {
              _dragTileId = spec.tileId;
              _dragStartPos = Offset(pl.x * step, pl.y * step);
              _dragPixelDelta.value = Offset.zero;
            } else {
              _dragTileId = null;
              _dragStartPos = null;
              _dragPixelDelta.value = Offset.zero;
            }
          });
        },
        onDragPixelDelta: (delta) {
          _dragPixelDelta.value = delta;
        },
        onPatchColor: (argb) => _patchColor(spec.tileId, argb),
      ),
    );
    return AnimatedPositioned(
      key: ValueKey('${widget.pageId}-${spec.tileId}'),
      duration: isDragging ? Duration.zero : IaMotion.tileSqueeze,
      curve: IaMotion.tileSqueezeCurve,
      left: left,
      top: top,
      width: pl.w * unit + (pl.w - 1) * widget.spacing,
      height: pl.h * unit + (pl.h - 1) * widget.spacing,
      child: isDragging && _dragStartPos != null
          ? ValueListenableBuilder<Offset>(
              valueListenable: _dragPixelDelta,
              builder: (_, delta, child) {
                final dx = (_dragStartPos!.dx + delta.dx)
                        .clamp(0.0, (columns - pl.w) * step) -
                    _dragStartPos!.dx;
                final dy =
                    math.max(0.0, _dragStartPos!.dy + delta.dy) - _dragStartPos!.dy;
                return Transform.translate(
                  offset: Offset(dx, dy),
                  child: child,
                );
              },
              child: tileChild,
            )
          : tileChild,
    );
  }
}

/// 单磁贴：多封面轮转 + 数据面换出 + 编辑态（隐形缩放/换位/删除/色板）。
class _LiveTile extends StatefulWidget {
  const _LiveTile({
    required this.pageId,
    required this.spec,
    required this.index,
    required this.band,
    required this.geom,
    required this.columns,
    required this.unit,
    required this.spacing,
    required this.editable,
    required this.editing,
    required this.onEnterEdit,
    required this.onGeometryDraft,
    required this.onGeometryCommit,
    required this.onDragActive,
    required this.onDragPixelDelta,
    required this.onPatchColor,
  });

  final String pageId;

  /// 轮转错峰槽位（墙内顺序）。
  final int index;
  final TileSpec spec;
  final TileBand band;
  final TileItemConfig geom;
  final int columns;
  final double unit;
  final double spacing;
  final bool editable;
  final bool editing;
  final VoidCallback onEnterEdit;
  final void Function(TileItemConfig g) onGeometryDraft;
  final VoidCallback onGeometryCommit;
  final void Function(bool active) onDragActive;
  final void Function(Offset delta) onDragPixelDelta;
  final void Function(int? argb) onPatchColor;

  @override
  State<_LiveTile> createState() => _LiveTileState();
}

class _LiveTileState extends State<_LiveTile>
    with SingleTickerProviderStateMixin {
  Timer? _editHoldTimer; // 3s 编辑长按（Raw Listener 计，不进竞技场）
  Offset? _holdOrigin;
  bool _menuOpenedInHold = false;

  /// 编辑态轻微抖动（持续小幅摆动，配合同档轻微缩小——iOS 图标编辑
  /// 手感的 WP 化）。只在编辑模式跑，进/出模式启停。
  late final AnimationController _wobble =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 260));

  /// 编辑拖拽路由态：按下时判定的区域 + 起始几何 + 累计位移。
  String? _region; // 'del' | 角/边 grip | 'body'
  TileItemConfig? _dragStart;
  Offset? _downLocal;
  Offset _dragDelta = Offset.zero; // 手柄拖拽累计位移（跟手量化用）
  RenderBox? _box;

  @override
  void didUpdateWidget(_LiveTile old) {
    super.didUpdateWidget(old);
    if (widget.editing != old.editing) {
      widget.editing ? _wobble.repeat() : _wobble.stop();
      if (!widget.editing) {
        _region = null;
      }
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
    final custom = widget.geom.colorArgb;
    if (custom != null) {
      return Color(custom);
    }
    return widget.spec.defaultColor;
  }

  Color get _onBg =>
      _bg.computeLuminance() > 0.5 ? const Color(0xE6000000) : context.ia.onAccent;

  // ── 编辑拖拽路由（单一立即受理识别器，区域判定在磁贴内） ──────────

  void _onDragDown(PointerDownEvent down) {
    _box = context.findRenderObject() as RenderBox?;
    _downLocal = _box?.globalToLocal(down.position);
    _dragStart = widget.geom;
    _dragDelta = Offset.zero;
    final size = _box?.size ?? Size.zero;
    final grip = _gripAt(_downLocal ?? Offset.zero, size);
    _region = grip;
    if (grip == 'body') {
      widget.onDragActive(true);
    }
  }

  /// 区域判定：×（右上 34×34）→ 角（42×42）→ 边（32 宽）→ 本体。
  String? _gripAt(Offset local, Size size) {
    const del = 34.0, corner = 42.0, edge = 32.0;
    if (local.dx >= size.width - del && local.dy <= del) {
      return 'del';
    }
    final cl = local.dx < corner && local.dy < corner;
    final cr = local.dx > size.width - corner && local.dy < corner;
    final bl = local.dx < corner && local.dy > size.height - corner;
    final br = local.dx > size.width - corner && local.dy > size.height - corner;
    if (cl) return 'cornerTL';
    if (cr) return 'cornerTR';
    if (bl) return 'cornerBL';
    if (br) return 'cornerBR';
    final inX = local.dx > corner && local.dx < size.width - corner;
    final inY = local.dy > corner && local.dy < size.height - corner;
    if (local.dy < edge && inX) return 'topEdge';
    if (local.dy > size.height - edge && inX) return 'bottomEdge';
    if (local.dx < edge && inY) return 'leftEdge';
    if (local.dx > size.width - edge && inY) return 'rightEdge';
    return 'body';
  }

  void _onDragUpdate(DragUpdateDetails d) {
    final start = _dragStart;
    final grip = _region;
    if (!widget.editing || start == null || grip == null) {
      return;
    }
    _dragDelta += d.delta;
    final dx = _dragDelta.dx, dy = _dragDelta.dy;
    if (grip == 'body') {
      // 1:1 跟手像素偏移 + 实时更新目标格触发邻居回流
      widget.onDragPixelDelta(_dragDelta);
      final step = widget.unit + widget.spacing;
      final x = (start.x ?? 0) + (dx / step).round();
      final y = (start.y ?? 0) + (dy / step).round();
      widget.onGeometryDraft(
        TileItemConfig(
          w: start.w,
          h: start.h,
          x: x.clamp(0, widget.columns - start.w!),
          y: math.max(0, y),
          colorArgb: start.colorArgb,
        ),
      );
      return;
    }
    if (grip == 'del') {
      return; // 删除在松手时执行
    }
    // 自由缩放：角=横纵同改 · 左右边=横 · 上下边=纵（unit 量化 + 锚边
    // 固定）——全程从起始几何 + 累计位移直接推导（无步进重置，无棘轮）。
    // 量化回**面积不变式形状**：w/h ∈ {1,2}——
    // 1×1 小 / 2×1 长 / 1×2 垂直 / 2×2 大，四种形态互转。
    final next = resizeFromGrip(
      start: start,
      grip: grip,
      dx: dx,
      dy: dy,
      unit: widget.unit,
      columns: widget.columns,
    );
    if (next.w != start.w ||
        next.h != start.h ||
        next.x != start.x ||
        next.y != start.y) {
      widget.onGeometryDraft(next);
    }
  }

  void _onDragUp(Offset global, bool moved) {
    final grip = _region;
    _region = null;
    if (!widget.editing) {
      return;
    }
    if (grip == 'del') {
      _dragStart = null;
      widget.spec.onDelete?.call();
      return;
    }
    if (grip == 'body') {
      widget.onDragActive(false);
      widget.onGeometryCommit();
      if (!moved) {
        _openColorSheet(context); // 编辑态点磁贴本体 = 换底色（原功能保留）
      }
      return;
    }
    _dragStart = null;
    widget.onGeometryCommit(); // 缩放：草稿终值落 v2
  }

  void _onDragCancel() {
    if (_region == 'body') {
      widget.onDragActive(false);
    }
    _region = null;
    _dragStart = null;
    _dragDelta = Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget.spec;
    return LayoutBuilder(builder: (context, box) {
      final faceSide = box.maxWidth;
      // 数据面按形状带取：小 = name；宽 = infoWide ?? name；
      // 竖 = infoTall ?? infoWide ?? name；大 = infoLarge ?? infoWide ?? infoTall ?? name。
      final dataBuilder = switch (widget.band) {
        TileBand.large =>
          spec.infoLarge ?? spec.infoWide ?? spec.infoTall ?? spec.name,
        TileBand.wide => spec.infoWide ?? spec.name,
        TileBand.tall => spec.infoTall ?? spec.infoWide ?? spec.name,
        TileBand.small => spec.name,
      };
      final faces = <Widget>[
        for (final c in spec.covers)
          ColoredBox(color: _bg, child: c(context, faceSide, _onBg)),
        if (dataBuilder != null)
          ColoredBox(color: _bg, child: dataBuilder(context, faceSide, _onBg)),
      ];

      // 编辑态：轻微抖动（水面漂浮感）+ 缩小同档
      final Widget body = widget.editing
          ? AnimatedBuilder(
              animation: _wobble,
              builder: (_, child) {
                final angle =
                    math.sin(_wobble.value * 2 * math.pi) * 0.011; // ≈±0.6°
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..rotateZ(angle)
                    ..scaleByDouble(0.975, 0.975, 1.0, 1.0),
                  child: child,
                );
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _FaceCycle(
                    index: widget.index,
                    faces: faces,
                    w: widget.geom.w ?? 1,
                    h: widget.geom.h ?? 1,
                    frozen: true,
                  ),
                ],
              ),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                _FaceCycle(
                  index: widget.index,
                  faces: faces,
                  w: widget.geom.w ?? 1,
                  h: widget.geom.h ?? 1,
                ),
              ],
            );

      final customColor = widget.geom.colorArgb == null
          ? null
          : Color(widget.geom.colorArgb!);
      final content = TileCustomColorScope(
        customColor: customColor,
        child: widget.editing
            ? body // 编辑态：抖动 body（拖拽路由层在 Stack 上层接管）
          : Listener(
              // 3s 持守计时走 Raw Listener（不进手势竞技场）：短长按菜单
              // （~500ms，页面级）与编辑长按（3s）互不吞——满 3s 时若菜单
              // 已被本磁贴打开，先收掉它再进编辑。
              onPointerDown: (d) {
                if (!widget.editable) {
                  return;
                }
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
              // PointerCancel 不作为取消条件：菜单路由弹出（500ms 长按
              // 菜单被本磁贴打开）会向命中目标派发 cancel——那是「收菜单
              // 再进编辑」设计路径的前半段，误杀 3s 计时会让带菜单磁贴
              // 永远进不了编辑。滚动类取消必有先行 move>24px（上面已挡）。
              onPointerCancel: (_) {},
              child: InkWell(
                onTap: spec.onTap,
                onLongPress: spec.onLongPress == null
                    ? null
                    : () {
                        _menuOpenedInHold = true;
                        spec.onLongPress!();
                      },
                child: body,
              ),
            ),
      );

      return Stack(
        children: [
          Positioned.fill(
            // 编辑/常态两态互斥挂载，共用同一 tile key（测试与调试锚点）
            // 底色已内嵌到各面 ColoredBox 中，3D 翻转时不再留下一块静止底板。
            child: KeyedSubtree(
                key: ValueKey('${widget.pageId}-tile-${spec.tileId}'),
                child: content),
          ),
          // 编辑态整体路由层：立即受理识别器（区域判定见上）
          if (widget.editing)
            Positioned.fill(
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: {
                  _EagerDragGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                          _EagerDragGestureRecognizer>(
                    () => _EagerDragGestureRecognizer(
                        debugOwner: '${widget.pageId}:${spec.tileId}',
                        onDown: _onDragDown,
                        onUpdate: _onDragUpdate,
                        onUp: _onDragUp,
                        onCancel: _onDragCancel),
                    (_) {},
                  ),
                },
                child: const SizedBox.expand(),
              ),
            ),
          if (widget.editing)
            // 右上 ×：删除磁贴（不可删磁贴置灰显示，点击无操作）
            Positioned(
              right: 4,
              top: 4,
              child: IgnorePointer(
                ignoring: true,
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(
                        alpha: spec.onDelete != null ? 0.45 : 0.20),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.close,
                    size: 17,
                    color: spec.onDelete != null
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.35),
                  ),
                ),
              ),
            ),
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
              child: Text('选择底色',
                  style: TextStyle(
                      fontSize: IaType.menu,
                      fontWeight: IaType.light,
                      color: context.ia.textHi)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: IaSpacing.l),
              child: Wrap(
                spacing: IaSpacing.m,
                runSpacing: IaSpacing.m,
                children: [
                  for (final (label, argb) in options)
                    GestureDetector(
                      onTap: () {
                        Navigator.of(sheetCtx).pop();
                        widget.onPatchColor(argb);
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
                                  color: context.ia.hairlineStrong),
                            ),
                            alignment: Alignment.center,
                            child: argb == widget.geom.colorArgb
                                ? Icon(Icons.check,
                                    size: 18,
                                    color: (argb == null
                                                ? Theme.of(sheetCtx)
                                                    .extension<IaPalette>()!
                                                    .accent
                                                : Color(argb))
                                            .computeLuminance() >
                                        0.5
                                        ? Colors.black
                                        : Colors.white)
                                : null,
                          ),
                          const SizedBox(height: IaSpacing.xs),
                          Text(label,
                              style: TextStyle(
                                  fontSize: 10.5, color: context.ia.textLow)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: IaSpacing.xl),
          ],
        ),
      ),
    );
  }
}

/// 多封面轮转 + 数据面换出：faces = [封面…] + 数据面（可缺省）。
/// **每片磁贴独立随机计数器**：换面后按随机间隔（3.2~8.4s）重排下一
/// 次，相位互不相关。换面动效按形态分型（面积不变式口径）：
/// 小正方形=每器随机二选一（绕纵轴水平反转 / 上下滚动）·
/// 水平长方形(2×1)=上下滚动 · 垂直长方形(1×2)=水平滚动 ·
/// 大正方形(2×2)=上下滚动。换面窗口 = [IaMotion.tileFlip] 620ms。
/// [frozen] = 编辑态冻结在封面面（参与上限照旧）。
class _FaceCycle extends StatefulWidget {
  const _FaceCycle({
    required this.index,
    required this.faces,
    required this.w,
    required this.h,
    this.frozen = false,
  });

  final int index;
  final List<Widget> faces;
  final int w;
  final int h;
  final bool frozen;

  @override
  State<_FaceCycle> createState() => _FaceCycleState();
}

class _FaceCycleState extends State<_FaceCycle>
    with SingleTickerProviderStateMixin {
  late final bool _animate =
      widget.index < IaMotion.tileFlipMaxItems && widget.faces.length > 1;

  late final AnimationController _swap =
      AnimationController(vsync: this, duration: IaMotion.tileFlip)
    ..addStatusListener((st) {
      if (st == AnimationStatus.completed && _next != null) {
        setState(() {
          _i = _next!;
          _next = null;
        });
      }
    });

  int _i = 0;
  int? _next; // 换面目标面下标（620ms 窗口内有效）
  String _motion = 'slideV'; // 本次换面动效（tick 时按形态/随机定）
  final math.Random _rng = math.Random();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (_animate && !widget.frozen) {
      _schedule();
    }
  }

  @override
  void didUpdateWidget(_FaceCycle old) {
    super.didUpdateWidget(old);
    if (widget.frozen != old.frozen) {
      if (widget.frozen) {
        _tick?.cancel();
        setState(() {
          _i = 0;
          _next = null;
        });
      } else if (_animate) {
        _schedule();
      }
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _swap.dispose();
    super.dispose();
  }

  /// 独立随机计数器：换面后重排下一次（3.2~8.4s，逐片互不相关）。
  void _schedule() {
    _tick = Timer(Duration(milliseconds: 3200 + _rng.nextInt(5200)), () {
      if (!mounted) {
        return;
      }
      if (!widget.frozen && widget.faces.length > 1) {
        final w = widget.w, h = widget.h;
        _motion = (w < 2 && h < 2)
            ? (_rng.nextBool() ? 'flip' : 'slideV') // 小片：随机二选一
            : ((w < 2 && h >= 2) ? 'slideH' : 'slideV'); // 垂直=水平滚
        setState(() => _next = (_i + 1) % widget.faces.length);
        _swap.duration =
            _motion == 'flip' ? IaMotion.tileFlip : IaMotion.tileSlide;
        _swap.forward(from: 0);
      }
      _schedule();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_animate) {
      return widget.faces[_i.clamp(0, widget.faces.length - 1)];
    }
    if (widget.frozen) {
      return widget.faces[0]; // 编辑态冻结封面面
    }
    return AnimatedBuilder(
      animation: _swap,
      builder: (context, _) {
        final next = _next;
        if (next == null) {
          return widget.faces[_i % widget.faces.length]; // 停留段零开销
        }
        final pp = Curves.easeInOutCubic.transform(_swap.value);
        final cur = widget.faces[_i];
        final inc = widget.faces[next];
        if (_motion == 'flip') {
          // Zune 风格绕纵轴 3D 翻转：前半程出面转至 90°，后半程入面自 -90° 转正。
          final angle = pp * math.pi;
          const mid = math.pi / 2;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (angle < mid)
                Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0016)
                    ..rotateY(angle),
                  child: cur,
                )
              else
                Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0016)
                    ..rotateY(angle - math.pi),
                  child: inc,
                ),
            ],
          );
        }
        // Zune 风格整面推拉滚动：垂直长条=水平推拉（slideH）/ 其余=上下推拉。
        final horizontal = _motion == 'slideH';
        final extent = _extentPx(context, horizontal: horizontal);
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Transform.translate(
                offset: horizontal
                    ? Offset(-pp * extent, 0)
                    : Offset(0, -pp * extent),
                child: cur,
              ),
              Transform.translate(
                offset: horizontal
                    ? Offset((1 - pp) * extent, 0)
                    : Offset(0, (1 - pp) * extent),
                child: inc,
              ),
            ],
          ),
        );
      },
    );
  }

  double _extentPx(BuildContext context, {required bool horizontal}) {
    final box = context.findRenderObject();
    if (box is RenderBox) {
      return horizontal ? box.size.width : box.size.height;
    }
    return 200;
  }
}
