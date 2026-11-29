/// 开屏胶片页（WP 锁屏口径）：整幅封面 + 胶片元素（齿孔条/帧号/胶片型号/
/// 颗粒噪点）+ 内置文案随机展示 + 锁屏时钟。点按换帧，末帧点按/跳过进主界面。
/// 每次冷启动展示；装配见 [FilmSplashGate]。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/design_tokens.dart';
import '../../state/splash_providers.dart';

/// 开屏闸门：主界面之上盖一层胶片开屏，点按/自动播完即揭幕。
class FilmSplashGate extends StatefulWidget {
  const FilmSplashGate({required this.child, super.key});

  final Widget child;

  @override
  State<FilmSplashGate> createState() => _FilmSplashGateState();
}

class _FilmSplashGateState extends State<FilmSplashGate> {
  bool _revealed = false;

  void _reveal() {
    if (mounted) {
      setState(() => _revealed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 420),
      child: _revealed
          ? KeyedSubtree(key: const ValueKey('app'), child: widget.child)
          : KeyedSubtree(key: const ValueKey('splash'), child: FilmSplashView(onDone: _reveal)),
    );
  }
}

/// 胶片开屏页。
class FilmSplashView extends ConsumerStatefulWidget {
  const FilmSplashView({required this.onDone, super.key});

  final VoidCallback onDone;

  @override
  ConsumerState<FilmSplashView> createState() => _FilmSplashViewState();
}

class _FilmSplashViewState extends ConsumerState<FilmSplashView> {
  final PageController _page = PageController();
  Timer? _advanceTimer;
  int _index = 0;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _armAutoAdvance();
  }

  @override
  void dispose() {
    _advanceTimer?.cancel();
    _page.dispose();
    super.dispose();
  }

  void _armAutoAdvance() {
    _advanceTimer?.cancel();
    _advanceTimer = Timer(const Duration(milliseconds: 3600), _advance);
  }

  /// 上滑推进：末帧则揭幕主界面。点按与自动推进同走此路径（带走带动画）。
  Future<void> _advance() async {
    final frames = ref.read(splashFramesProvider).value;
    if (_finished ||
        frames == null ||
        _index >= frames.length - 1) {
      _finish();
      return;
    }
    await _page.nextPage(
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic);
  }

  void _finish() {
    if (_finished) {
      return;
    }
    _finished = true;
    _advanceTimer?.cancel();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final framesAsync = ref.watch(splashFramesProvider);
    final frames = framesAsync.value;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (frames == null)
            const Center(
                child: Text('iA-MUSIC COLOR 400',
                    style: TextStyle(
                        fontSize: 11.5,
                        letterSpacing: 2,
                        color: Colors.white24)))
          else
            // 竖向胶片带：齿孔/帧号/颗粒随片走带（真胶片口径）；
            // 末帧继续上滑 → 过滑通知揭幕主界面。
            NotificationListener<OverscrollNotification>(
              onNotification: (n) {
                // 末页上滑 = 向尾缘正向过滑 → 揭幕主界面
                if (n.overscroll > 0) {
                  _finish();
                  return true;
                }
                return false;
              },
              child: PageView(
                controller: _page,
                scrollDirection: Axis.vertical,
                onPageChanged: (i) {
                  setState(() => _index = i);
                  _armAutoAdvance();
                },
                children: [
                  for (var i = 0; i < frames.length; i++)
                    _framePage(frames[i], i, frames.length),
                ],
              ),
            ),
          // 跳过（固定浮层）
          Positioned(
            right: IaSpacing.xl,
            top: 30,
            child: GestureDetector(
              onTap: _finish,
              child: Text('跳过 ›',
                  style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withValues(alpha: 0.55))),
            ),
          ),
        ],
      ),
    );
  }

  /// 单帧页：封面/黑底 + 齿孔条（随片走带）+ 帧号 + 颗粒 + 时钟 + 文案。
  Widget _framePage(SplashFrame frame, int index, int total) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 封面帧（有图）或胶片黑底
        if (frame.coverPath != null)
          Image.file(File(frame.coverPath!),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  const ColoredBox(color: Color(0xFF101010))),
        // 压暗 scrim（锁屏文字可读）
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.45),
                Colors.transparent,
                Colors.black.withValues(alpha: 0.62),
              ],
              stops: const [0, 0.45, 1],
            ),
          ),
        ),
        // 颗粒噪点（胶片感；按帧号播种——逐帧不同）
        IgnorePointer(
            child: CustomPaint(painter: _GrainPainter(seed: index))),
        // 上下齿孔条（随片走带）
        const Align(
            alignment: Alignment.topCenter, child: _SprocketStrip()),
        const Align(
            alignment: Alignment.bottomCenter, child: _SprocketStrip()),
        // 胶片型号 + 帧号（锁屏口径的「胶片字」）
        Positioned(
          left: IaSpacing.xl,
          top: 34,
          child: Text(
            'iA-MUSIC COLOR 400  ·  ▸ ${frame.code}',
            style: TextStyle(
                fontSize: 11.5,
                letterSpacing: 2,
                color: Colors.white.withValues(alpha: 0.45)),
          ),
        ),
        // 锁屏时钟 + 日期 + 随机文案
        Positioned(
          left: IaSpacing.xl,
          right: IaSpacing.xl,
          bottom: 52,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_clock(),
                  style: TextStyle(
                      fontSize: 58,
                      height: 1,
                      fontWeight: IaType.light,
                      color: Colors.white,
                      fontFeatures: const [FontFeature.tabularFigures()])),
              const SizedBox(height: IaSpacing.xs),
              Text(_dateLine(),
                  style: TextStyle(
                      fontSize: 14,
                      color: Colors.white.withValues(alpha: 0.7))),
              const SizedBox(height: IaSpacing.l),
              Text(frame.tagline,
                  style: TextStyle(
                      fontSize: 22,
                      height: 1.3,
                      fontWeight: IaType.light,
                      color: Colors.white.withValues(alpha: 0.92))),
            ],
          ),
        ),
        // 帧点
        Positioned(
          right: IaSpacing.xl,
          bottom: 56,
          child: Row(
            children: [
              for (var i = 0; i < total; i++)
                Container(
                  width: i == _index ? 14 : 6,
                  height: 6,
                  margin: const EdgeInsets.only(left: 5),
                  decoration: BoxDecoration(
                    color: i == _index
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _clock() {
    final n = DateTime.now();
    return '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
  }

  String _dateLine() {
    final n = DateTime.now();
    const week = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return '${n.year}年${n.month}月${n.day}日 ${week[n.weekday - 1]}';
  }
}

/// 胶片穿孔条：黑带 + 一排打孔圆角矩形（孔数由自身宽度导出）。
class _SprocketStrip extends StatelessWidget {
  const _SprocketStrip();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const holeW = 16.0;
      const holeH = 10.0;
      final count =
          box.maxWidth.isFinite ? (box.maxWidth / (holeW + 10)).floor() : 8;
    return Container(
      height: 22,
      color: Colors.black,
      alignment: Alignment.center,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < count; i++)
            Container(
              width: holeW,
              height: holeH,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
        ],
      ),
    );
    });
  }
}

/// 胶片颗粒噪点（播种随机白点，逐帧不同——重影感）。
class _GrainPainter extends CustomPainter {
  const _GrainPainter({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final rng = Random(seed * 7919 + 13);
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.05);
    for (var i = 0; i < 220; i++) {
      canvas.drawCircle(
          Offset(rng.nextDouble() * size.width, rng.nextDouble() * size.height),
          rng.nextDouble() * 1.1 + 0.3,
          paint);
    }
  }

  @override
  bool shouldRepaint(_GrainPainter old) => old.seed != seed;
}
