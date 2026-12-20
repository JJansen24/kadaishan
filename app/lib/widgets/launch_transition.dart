import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import 'book_splash_icon.dart';

/// 首页在下方并行准备。展开的内页成为窗口，最后延伸到四个屏幕边角。
class LaunchTransition extends StatefulWidget {
  const LaunchTransition({
    super.key,
    required this.onFinished,
    this.duration = const Duration(milliseconds: 1650),
  });

  final VoidCallback onFinished;
  final Duration duration;

  @override
  State<LaunchTransition> createState() => _LaunchTransitionState();
}

class _LaunchTransitionState extends State<LaunchTransition>
    with SingleTickerProviderStateMixin {
  late final _clock =
      AnimationController(vsync: this, duration: widget.duration)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) _finish();
        });
  bool _started = false;
  bool _finished = false;

  void _finish() {
    if (!mounted || _finished) return;
    _finished = true;
    _clock.stop();
    widget.onFinished();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) ||
        widget.duration == Duration.zero) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _finish());
    } else if (!_started) {
      _started = true;
      _clock.forward();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return const SizedBox.shrink();
    final paper = context.c.paper;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _finish,
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, box) {
            final side = math.min(300.0, box.biggest.shortestSide);
            return AnimatedBuilder(
              animation: _clock,
              builder: (context, _) {
                final t = _clock.value;
                final turn = const Interval(.035, .69).transform(t);
                final reveal = const Interval(
                  .705,
                  1,
                  curve: Curves.easeInOutCubic,
                ).transform(t);
                final dissolve = const Interval(
                  .702,
                  .855,
                  curve: Curves.easeInOut,
                ).transform(t);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _PageWindow(paper, side, reveal, t >= .702),
                    ),
                    if (dissolve < 1)
                      Center(
                        child: Transform.scale(
                          scale: 1 + reveal * .65,
                          child: Opacity(
                            opacity: 1 - dissolve,
                            child: SizedBox.square(
                              dimension: side,
                              child: BookSplashIcon(
                                pageTurn: turn,
                                starPulse: math.sin(turn * math.pi),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _PageWindow extends CustomPainter {
  const _PageWindow(this.color, this.side, this.progress, this.open);
  final Color color;
  final double side, progress;
  final bool open;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Offset.zero & size;
    final paint = Paint()..color = color;
    if (!open) {
      canvas.drawRect(screen, paint);
      return;
    }
    final pages = Rect.fromCenter(
      center: screen.center,
      width: side * .70,
      height: side * .39,
    );
    final window = Rect.lerp(pages, screen.inflate(1), progress)!;
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(screen.inflate(2))
      ..addRRect(
        RRect.fromRectAndRadius(window, Radius.circular(12 * (1 - progress))),
      );
    canvas.drawPath(mask, paint);
  }

  @override
  bool shouldRepaint(_PageWindow old) =>
      progress != old.progress ||
      color != old.color ||
      side != old.side ||
      open != old.open;
}
