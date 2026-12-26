import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// 黑色遮罩和媒体分层绘制，拖动中透出真实的来源页。松手以后沿用
/// Navigator 的反向动画，从当前缩放继续收起，不额外等待一次退出动画。
class PreviewRoute extends PageRouteBuilder<void> {
  PreviewRoute({required WidgetBuilder builder})
    : super(
        opaque: false,
        allowSnapshotting: false,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 225),
        pageBuilder: (context, _, _) => builder(context),
      );

  late final AnimationController _pull;

  @override
  void install() {
    super.install();
    _pull = AnimationController.unbounded(vsync: navigator!);
  }

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final height = MediaQuery.sizeOf(context).height;
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _pull,
      child: child,
      builder: (_, page) {
        final dy = _pull.value;
        final pulling = dy > 0;
        final leaving = pulling && animation.status == AnimationStatus.reverse;
        final end = leaving
            ? Curves.easeOutCubic.transform(1 - animation.value)
            : 0.0;
        // 渐进阻尼，拖过阈值仍会变小，手指往回移则沿原曲线放大。
        final progress = dy / (height * .38 + dy);
        final scale = reduced ? 1.0 : (1 - .62 * progress) * (1 - .74 * end);
        final offset =
            dy * (1 - .30 * progress) + (reduced ? 0 : height * .09 * end);
        final opacity = leaving
            ? 1 - Curves.easeIn.transform(1 - animation.value)
            : Curves.easeOut.transform(animation.value);
        return ColoredBox(
          color: Colors.black.withValues(
            alpha: opacity * (1 - progress * 1.22).clamp(0, 1) * (1 - end),
          ),
          child: Transform.translate(
            transformHitTests: false,
            offset: Offset(0, offset),
            child: Transform.scale(
              transformHitTests: false,
              scale: scale,
              child: Opacity(
                opacity: opacity,
                child: HeroMode(enabled: !pulling, child: page!),
              ),
            ),
          ),
        );
      },
    );
  }
}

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

class _PullToCloseState extends State<PullToClose> {
  AnimationController? get _pull {
    final route = ModalRoute.of(context);
    return route is PreviewRoute ? route._pull : null;
  }

  int _pointers = 0;
  bool _multi = false;
  bool _dragging = false;
  double _distance = 0;

  void _reset() {
    _distance = 0;
    if (_dragging) {
      _dragging = false;
      widget.onDragging?.call(false);
    }
    final pull = _pull;
    if (pull != null && pull.value > 0) {
      pull.animateTo(
        0,
        duration: const Duration(milliseconds: 235),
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
    _distance = (_distance + details.delta.dy).clamp(0.0, double.infinity);
    _pull?.value = _distance;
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
        onVerticalDragStart: enabled
            ? (_) {
                final pull = _pull;
                pull?.stop();
                _distance = pull?.value ?? 0;
              }
            : null,
        onVerticalDragUpdate: enabled ? _update : null,
        onVerticalDragEnd: enabled ? _end : null,
        onVerticalDragCancel: enabled ? _reset : null,
        child: widget.child,
      ),
    );
  }
}
