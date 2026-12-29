import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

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
  AnimationStyle? sheetAnimationStyle,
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
      : sheetAnimationStyle,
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
  BottomSheet? get sheet => widget.sheet
      ? context.findAncestorWidgetOfExactType<BottomSheet>()
      : null;

  void _update(double dy) {
    if (_closing || dy == 0 || (_distance == 0 && dy < 0)) return;
    final surface = sheet;
    final ctrl = surface?.animationController;
    if (_distance == 0) {
      if (ModalRoute.isCurrentOf(context) == false ||
          ctrl?.isAnimating == true) {
        return;
      }
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || box.size.height == 0) return;
      _height = box.size.height;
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
    if (_closing || _distance == 0) return;
    final threshold = (_height * .14).clamp(36.0, 86.0);
    final close =
        !cancel &&
        velocity > -400 &&
        (_distance >= threshold || (_distance >= 12 && velocity > 550));
    final surface = sheet;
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
        _slide.animateTo(0, duration: const Duration(milliseconds: 170));
      } else {
        Navigator.pop(context);
      }
      return;
    }
    if (surface != null) {
      surface.animationController?.forward();
    } else {
      _slide.animateTo(
        0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
      );
    }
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
