import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_motion.dart';

/// 让内容区与标题共享同一条下拉轨迹，列表仍优先消费正常滚动。
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  Color? barrierColor,
  ShapeBorder? shape,
  BoxConstraints? constraints,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  bool showDragHandle = false,
}) => showModalBottomSheet<T>(
  context: context,
  backgroundColor: backgroundColor,
  barrierColor: barrierColor,
  shape: shape,
  constraints: constraints,
  isScrollControlled: isScrollControlled,
  useSafeArea: useSafeArea,
  enableDrag: false,
  showDragHandle: false,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : AppMotion.sheet,
  builder: (ctx) => DragDismiss(
    sheet: true,
    child: showDragHandle
        ? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 32,
                child: Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.onSurface
                          .withValues(alpha: .24),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
              Flexible(child: builder(ctx)),
            ],
          )
        : builder(ctx),
  ),
);

class DragDismiss extends StatefulWidget {
  const DragDismiss({
    super.key,
    required this.child,
    this.sheet = false,
    this.onDismiss,
  });
  final Widget child;
  final bool sheet;
  final VoidCallback? onDismiss;
  @override
  State<DragDismiss> createState() => _DragDismissState();
}

class _DragDismissState extends State<DragDismiss>
    with SingleTickerProviderStateMixin {
  late final _slide = AnimationController.unbounded(vsync: this);
  VelocityTracker? _tracker;
  double _distance = 0;
  double _height = 0;
  bool _scrolling = false;
  bool _closing = false;
  bool _tracking = false;
  bool _settling = false;
  double _startOffset = 0;
  double _settleFrom = 0;
  BottomSheet? get sheet => widget.sheet
      ? context.findAncestorWidgetOfExactType<BottomSheet>()
      : null;

  void _update(double dy) {
    if (_closing || dy == 0 || (_distance == 0 && dy < 0)) return;
    final surface = sheet;
    final ctrl = surface?.animationController;
    if (!_tracking) {
      if (ModalRoute.isCurrentOf(context) == false ||
          ctrl?.status == AnimationStatus.reverse) {
        return;
      }
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || box.size.height == 0) return;
      _height = box.size.height;
      _tracking = true;
      _distance = 0;
      if (ctrl != null && ctrl.isAnimating) {
        // 中途接手时将曲线进度换回实际位置，切到线性跟手不会跳帧。
        final curve = _settling
            ? Split(_settleFrom, endCurve: AppMotion.arrive)
            : AppMotion.arrive;
        _distance = _height * (1 - curve.transform(ctrl.value));
        ctrl.stop();
      } else if (_settling && ctrl == null) {
        _slide.stop();
        _distance = _slide.value;
      }
      _startOffset = _settling ? 0 : _distance;
      _settling = false;
      surface?.onDragStart?.call(DragStartDetails());
    }
    _distance = (_distance + dy).clamp(0.0, _height * .98);
    if (ctrl != null) {
      ctrl.value = 1 - _distance / _height;
    } else {
      _slide.value = _distance;
    }
  }

  void _finish([double velocity = 0, bool cancel = false]) {
    _scrolling = false;
    if (_closing || !_tracking) return;
    _tracking = false;
    final threshold = (_height * .14).clamp(36.0, 86.0);
    final travel = _distance - _startOffset;
    final close =
        !cancel &&
        velocity > -400 &&
        (travel >= threshold || (travel >= 12 && velocity > 550));
    final surface = sheet;
    final ctrl = surface?.animationController;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final pulled = _distance;
    _distance = 0;
    surface?.onDragEnd?.call(
      DragEndDetails(
        primaryVelocity: velocity,
        velocity: Velocity(pixelsPerSecond: Offset(0, velocity)),
      ),
      isClosing: close,
    );
    if (close && ModalRoute.isCurrentOf(context) != false) {
      _closing = true;
      if (widget.onDismiss != null) {
        widget.onDismiss!();
        _closing = false;
        _settle(null, reduced);
      } else {
        Navigator.pop(context);
        if (!reduced &&
            ctrl != null &&
            ctrl.status == AnimationStatus.reverse) {
          // 松手后原生 Split 在下行区间是线性的。沿用路由控制器与遮罩，
          // 从手指最后的速度出发，接近屏幕边缘时逐渐减速。
          final remaining = _height * ctrl.value;
          final speed = velocity.clamp(0.0, 6 * _height);
          final ms =
              (AppMotion.panelOut.inMilliseconds *
                      ctrl.value /
                      (1 + .12 * speed / _height))
                  .clamp(125.0, 310.0);
          final slope = (speed * ms / (1000 * remaining)).clamp(.18, 2.8);
          ctrl.animateBack(
            0,
            duration: Duration(milliseconds: ms.round()),
            curve: Cubic(.26, .26 * slope, .56, 1),
          );
        }
      }
      return;
    }
    if (pulled > 0) _settle(ctrl, reduced);
  }

  void _settle(AnimationController? ctrl, bool reduced) {
    // 显式指定回弹时间，否则短拉 5% 仅得到约 20 ms 的动画。
    // 原生 BottomSheet.onDragEnd 已将余下的进度映射到入场曲线。
    _settling = true;
    _settleFrom = ctrl?.value ?? 0;
    final ticker = (ctrl ?? _slide).animateTo(
      ctrl == null ? 0 : 1,
      duration: reduced ? Duration.zero : AppMotion.settle,
      curve: ctrl == null ? AppMotion.arrive : Curves.linear,
    );
    ticker.then((_) => _settling = false);
  }

  // 先把弹层推回原位，余下的位移再交给列表。
  double _consumePull(ScrollMetrics metrics, double delta) {
    if (metrics.axisDirection != AxisDirection.down ||
        metrics.pixels != metrics.minScrollExtent ||
        (delta <= 0 && _distance == 0)) {
      return delta;
    }
    _scrolling = true;
    final before = _distance;
    _update(delta);
    return delta > 0 ? 0 : delta + before - _distance;
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axisDirection != AxisDirection.down) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      _scrolling = true;
      _update(-n.overscroll);
    } else if (n is ScrollUpdateNotification && n.dragDetails != null) {
      if (n.metrics.pixels < n.metrics.minScrollExtent) {
        _scrolling = true;
        _update(-(n.scrollDelta ?? 0));
      } else if (_scrolling) {
        _update(-(n.scrollDelta ?? 0));
      }
    } else if (n is ScrollEndNotification && _scrolling) {
      _finish(n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    final content = Listener(
      onPointerDown: (e) {
        _tracker = VelocityTracker.withKind(e.kind)
          ..addPosition(e.timeStamp, e.position);
      },
      onPointerMove: (e) => _tracker?.addPosition(e.timeStamp, e.position),
      onPointerCancel: (_) {
        if (_scrolling) _finish(0, true);
      },
      onPointerUp: (_) {
        if (_scrolling) {
          _finish(_tracker?.getVelocity().pixelsPerSecond.dy ?? 0);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragUpdate: (d) => _update(d.delta.dy),
        onVerticalDragEnd: (d) => _finish(d.primaryVelocity ?? 0),
        onVerticalDragCancel: () {
          if (!_scrolling) _finish(0, true);
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: ScrollConfiguration(
            behavior: behavior.copyWith(
              physics: _PullPhysics(
                _consumePull,
                behavior.getScrollPhysics(context),
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
    if (widget.sheet) return content;
    return AnimatedBuilder(
      animation: _slide,
      child: content,
      builder: (_, child) =>
          Transform.translate(offset: Offset(0, _slide.value), child: child),
    );
  }
}

class _PullPhysics extends ScrollPhysics {
  const _PullPhysics(this.consume, ScrollPhysics? parent)
    : super(parent: parent);

  final double Function(ScrollMetrics, double) consume;

  @override
  _PullPhysics applyTo(ScrollPhysics? ancestor) =>
      _PullPhysics(consume, buildParent(ancestor));

  @override
  double applyPhysicsToUserOffset(ScrollMetrics position, double offset) {
    return super.applyPhysicsToUserOffset(position, consume(position, offset));
  }
}
