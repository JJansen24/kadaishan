import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme/app_motion.dart';

/// 只在状态变更时播放一次。切换图片、首次渲染或减弱动态时不播放。
class ActionPulse extends StatefulWidget {
  const ActionPulse({
    super.key,
    required this.value,
    required this.child,
    this.amount = .16,
  });
  final Object value;
  final Widget child;
  final double amount;
  @override
  State<ActionPulse> createState() => _ActionPulseState();
}

class _ActionPulseState extends State<ActionPulse>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: AppMotion.menu,
    value: 1,
  );
  @override
  void didUpdateWidget(ActionPulse old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !MediaQuery.disableAnimationsOf(context)) {
      _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _pulse,
    child: widget.child,
    builder: (_, child) {
      final t = _pulse.value;
      final wave = t == 1 ? 0.0 : math.sin(t * math.pi * 1.65) * (1 - t);
      return Transform.scale(
        scale: 1 + widget.amount * wave,
        transformHitTests: false,
        child: child,
      );
    },
  );
}

/// 同一位置上下交接数字。一次批量操作也只滚动一格。
class RollingCount extends StatelessWidget {
  const RollingCount(this.value, {super.key});
  final int value;

  static Widget _transition(Widget child, Animation<double> animation) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (_, body) {
        final dy = animation.status == AnimationStatus.reverse ? -1.0 : 1.0;
        return FractionalTranslation(
          translation: Offset(0, dy * (1 - animation.value)),
          child: body,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(
      '$value',
      key: ValueKey(value),
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    );
    if (MediaQuery.disableAnimationsOf(context)) return text;
    return Semantics(
      label: '$value',
      excludeSemantics: true,
      child: ClipRect(
        child: AnimatedSwitcher(
          duration: AppMotion.settle,
          switchInCurve: AppMotion.arrive,
          switchOutCurve: const FlippedCurve(AppMotion.arrive),
          transitionBuilder: _transition,
          child: text,
        ),
      ),
    );
  }
}
