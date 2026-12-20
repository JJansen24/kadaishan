import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import 'book_splash_icon.dart';

/// 启动页 → 首页的完整过渡：
/// 图标交叉淡入 → 缓慢放大 → 书页翻动 → 整页翻到首页。
class LaunchTransition extends StatefulWidget {
  const LaunchTransition({
    super.key,
    required this.onFinished,
    this.duration = const Duration(milliseconds: 1900),
  });

  final VoidCallback onFinished;
  final Duration duration;

  @override
  State<LaunchTransition> createState() => _LaunchTransitionState();
}

class _LaunchTransitionState extends State<LaunchTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const _vectorFade = Interval(.02, .10, curve: Curves.easeOut);
  static const _grow = Interval(.10, .34, curve: Curves.easeOutCubic);
  static const _pageTurn = Interval(.34, .68, curve: Curves.easeInOutCubic);
  static const _finalTurn = Interval(.68, 1, curve: Curves.easeInOutCubic);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onFinished();
      })
      ..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return AbsorbPointer(
      child: LayoutBuilder(
        builder: (context, box) {
          return AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;
              final vector = _vectorFade.transform(t);
              final grow = _grow.transform(t);
              final pageTurn = _pageTurn.transform(t);
              final finalTurn = _finalTurn.transform(t);

              final iconScale = 1 + .32 * grow;
              final starPulse = math.sin(math.pi * pageTurn);

              final finalAngle = -math.pi / 2 * finalTurn;
              final finalLift = math.sin(math.pi * finalTurn);
              final edge = box.maxWidth * math.cos(math.pi / 2 * finalTurn);
              final finalMatrix = Matrix4.identity()
                ..setEntry(3, 2, .0012)
                ..rotateY(finalAngle);

              return Stack(
                fit: StackFit.expand,
                children: [
                  // 翻页时投在首页上的阴影
                  Positioned(
                    left: edge - 70,
                    width: 140,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: .22 * finalLift),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Transform(
                    alignment: Alignment.centerLeft,
                    transform: finalMatrix,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: c.paper),
                        Center(
                          child: SizedBox(
                            width: 128,
                            height: 128,
                            child: Transform.scale(
                              scale: iconScale,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (vector < 1)
                                    Opacity(
                                      opacity: 1 - vector,
                                      child: Image.asset(
                                        'assets/splash_icon.png',
                                        fit: BoxFit.contain,
                                        filterQuality: FilterQuality.high,
                                      ),
                                    ),
                                  Opacity(
                                    opacity: vector,
                                    child: BookSplashIcon(
                                      pageTurn: pageTurn,
                                      starPulse: starPulse,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                colors: [
                                  Colors.black.withValues(
                                    alpha: .34 * finalTurn,
                                  ),
                                  Colors.transparent,
                                  Colors.white.withValues(
                                    alpha: .10 * finalLift,
                                  ),
                                  Colors.black.withValues(
                                    alpha: .18 * finalTurn,
                                  ),
                                ],
                                stops: const [0, .22, .80, 1],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
