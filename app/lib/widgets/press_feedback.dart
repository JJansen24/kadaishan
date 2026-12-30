import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_motion.dart';

/// 只观察指针，不加入手势竞争。轻点即使在同一帧内松开也有反馈，业务点击不等待动画。
class PressFeedback extends StatefulWidget {
  const PressFeedback({
    super.key,
    required this.child,
    this.enabled = true,
    this.scale = .93,
  });

  final Widget child;
  final bool enabled;
  final double scale;

  @override
  State<PressFeedback> createState() => _PressFeedbackState();
}

class _PressFeedbackState extends State<PressFeedback>
    with SingleTickerProviderStateMixin {
  late final _amount = AnimationController(
    vsync: this,
    lowerBound: -.2,
    value: 0,
  );
  PointerDownEvent? _down;

  void _start(PointerDownEvent event) {
    if (_down != null || event.buttons != kPrimaryButton) return;
    _down = event;
    _amount
        .animateTo(
          1,
          duration: const Duration(milliseconds: 78),
          curve: Curves.easeOutQuad,
        )
        .then((_) {
          if (mounted && _down == null) _release();
        });
  }

  void _release() {
    _amount.animateBack(
      0,
      duration: const Duration(milliseconds: 315),
      curve: AppMotion.release,
    );
  }

  void _cancel(PointerEvent event) {
    if (_down?.pointer != event.pointer) return;
    _down = null;
    _release();
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !MediaQuery.disableAnimationsOf(context);
    if (!enabled) {
      _down = null;
      if (_amount.isAnimating || _amount.value != 0) _amount.value = 0;
    }
    return Listener(
      onPointerDown: enabled ? _start : null,
      onPointerMove: (event) {
        final down = _down;
        if (down != null &&
            (event.position - down.position).distanceSquared >
                kTouchSlop * kTouchSlop) {
          _cancel(event);
        }
      },
      onPointerCancel: _cancel,
      onPointerUp: (event) {
        if (_down?.pointer != event.pointer) return;
        _down = null;
        if (!_amount.isAnimating) _release();
      },
      child: AnimatedBuilder(
        animation: _amount,
        child: widget.child,
        builder: (_, child) => Transform.scale(
          transformHitTests: false,
          scale: enabled ? 1 - (1 - widget.scale) * _amount.value : 1,
          child: child,
        ),
      ),
    );
  }
}
