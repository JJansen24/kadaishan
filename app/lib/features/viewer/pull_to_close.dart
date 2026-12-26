import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// 在图片缩放层内部或视频画面上识别单指下拉，播放器控制条不参与。
class PullToClose extends StatefulWidget {
  const PullToClose({
    super.key,
    required this.child,
    this.enabled = true,
    this.onDragging,
  });

  final Widget child;
  final bool enabled;
  final ValueChanged<bool>? onDragging;

  @override
  State<PullToClose> createState() => _PullToCloseState();
}

class _PullToCloseState extends State<PullToClose>
    with SingleTickerProviderStateMixin {
  late final _offset = AnimationController.unbounded(vsync: this);
  int _pointers = 0;
  bool _multi = false;
  bool _dragging = false;
  double _distance = 0;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _reset() {
    _distance = 0;
    if (_dragging) {
      _dragging = false;
      widget.onDragging?.call(false);
    }
    if (_offset.value > 0) {
      _offset.animateTo(
        0,
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _down(PointerDownEvent event) {
    if (++_pointers == 2) {
      // 同一次双指操作中，先松开一根手指也不应变成下拉退出。
      setState(() => _multi = true);
      _reset();
    }
  }

  void _up(PointerEvent event) {
    if (--_pointers == 0 && _multi) setState(() => _multi = false);
  }

  void _update(DragUpdateDetails details) {
    if (_multi || !widget.enabled) return;
    _distance += details.delta.dy;
    _offset.value = _distance.clamp(0.0, double.infinity);
    if (!_dragging && _distance > 8) {
      _dragging = true;
      widget.onDragging?.call(true);
    }
  }

  Future<void> _end(DragEndDetails details) async {
    final threshold = (MediaQuery.sizeOf(context).height * .14).clamp(
      72.0,
      120.0,
    );
    final speed = details.velocity.pixelsPerSecond.dy;
    final dismiss = _distance >= threshold || (_distance >= 36 && speed > 900);
    if (dismiss &&
        speed > -500 &&
        !_multi &&
        widget.enabled &&
        ModalRoute.isCurrentOf(context) == true &&
        await Navigator.of(context).maybePop()) {
      return;
    }
    if (mounted) _reset();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !_multi;
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: (event) {
        _reset();
        _up(event);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragUpdate: enabled ? _update : null,
        onVerticalDragEnd: enabled ? _end : null,
        onVerticalDragCancel: enabled ? _reset : null,
        child: AnimatedBuilder(
          animation: _offset,
          child: widget.child,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, _offset.value),
            child: Transform.scale(
              scale: 1 - (_offset.value / 320).clamp(0.0, 1.0) * .16,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
