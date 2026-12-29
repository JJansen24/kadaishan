import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_motion.dart';

import '../../widgets/preview_anchor.dart';

/// 下拉和退场共用同一棵渲染树，视频纹理直到退场结束才释放。
class PreviewRoute extends PageRouteBuilder<void> {
  PreviewRoute({required WidgetBuilder builder})
    : super(
        opaque: false,
        allowSnapshotting: false,
        transitionDuration: const Duration(milliseconds: 325),
        reverseTransitionDuration: AppMotion.panelOut,
        pageBuilder: (context, _, _) => builder(context),
      );

  // 等退场结束再让列表移除待删项，避免落点在动画中途移动。
  static Future<void> show(BuildContext context, WidgetBuilder builder) async {
    final route = PreviewRoute(builder: builder);
    await Navigator.of(context).push<void>(route);
    await route.completed;
  }

  late final AnimationController _pull;
  PreviewAnchorBox? _source;
  Rect? _target;
  double _ratio = 1;
  bool _closing = false;

  void _start(Object? tag, double ratio, Size screen) {
    if (_closing) return;
    _pull.stop();
    _restore();
    _ratio = ratio.isFinite && ratio > 0 ? ratio : 1;
    final source = PreviewAnchor.find(tag);
    _target = source?.visibleTarget(Offset.zero & screen);
    if (_target != null) _source = source;
  }

  void _restore() {
    _source?.opacity = 1;
    _source = null;
  }

  void _syncSource() {
    if (_closing) {
      if (animation!.value <= .22) _restore();
    } else {
      _source?.opacity = _pull.value > 0 ? 0 : 1;
    }
  }

  @override
  void install() {
    super.install();
    _pull = AnimationController.unbounded(vsync: navigator!)
      ..addListener(_syncSource);
    animation!.addListener(_syncSource);
  }

  @override
  bool didPop(void result) {
    _closing = _pull.value > 0;
    _pull.stop();
    return super.didPop(result);
  }

  @override
  void dispose() {
    _restore();
    animation!.removeListener(_syncSource);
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
    final screen = MediaQuery.sizeOf(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedBuilder(
      animation: _pull,
      child: child,
      builder: (_, page) {
        final dy = _pull.value;
        final pulling = dy > 0;
        final t = _closing ? 1 - animation.value : 0.0;
        final end = AppMotion.arrive.transform(t);
        final center = screen.center(Offset.zero);
        final distance = (dy / screen.height).clamp(0.0, .68);
        final dragScale = 1 - distance * .78;
        final dragCenter = center + Offset(0, dy * .8);
        final target = _target;
        final media = applyBoxFit(
          BoxFit.contain,
          Size(_ratio, 1),
          screen,
        ).destination;
        // 保持单一缩放比例，列表的裁切靠圆角遮罩过渡，不把照片压扁成格子。
        // 回到首页大卡片时，原卡有时比下拉中的画面大。按落点铺满，
        // 避免最后交接给原图时突然放大一截。
        final finalScale = target == null
            ? dragScale * .72
            : math.max(
                target.width / media.width,
                target.height / media.height,
              );
        final lift = Curves.easeOut.transform((distance / .16).clamp(0.0, 1.0));
        final scale = reduced
            ? 1.0
            : dragScale + (finalScale - dragScale) * end;
        final offset =
            Offset.lerp(
              dragCenter,
              target?.center ?? dragCenter + Offset(0, screen.height * .08),
              reduced ? 0 : end,
            )! -
            center;
        final opacity = _closing && target != null && !reduced
            ? 1 - const Interval(.78, 1, curve: Curves.easeInOut).transform(t)
            : AppMotion.blend.transform(animation.value);
        final shade = (1 - distance * 1.6).clamp(0.0, 1.0) * (1 - end);
        return ColoredBox(
          color: Colors.black.withValues(alpha: shade * opacity),
          child: ClipRRect(
            clipBehavior: pulling && !reduced ? Clip.antiAlias : Clip.none,
            clipper: pulling && !reduced
                ? _ReturnClip(
                    center + offset,
                    media * scale,
                    target?.size,
                    end,
                    18 * lift,
                  )
                : null,
            child: Transform.translate(
              transformHitTests: false,
              offset: offset,
              child: Transform.scale(
                transformHitTests: false,
                scale: scale,
                child: Opacity(opacity: opacity, child: page!),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ReturnClip extends CustomClipper<RRect> {
  const _ReturnClip(this.center, this.frame, this.tile, this.t, this.radius);
  final double radius;
  final Offset center;
  final Size frame;
  final Size? tile;
  final double t;
  @override
  RRect getClip(Size size) {
    final visible = Size.lerp(frame, tile ?? frame, t)!;
    return RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: center,
        width: visible.width,
        height: visible.height,
      ),
      Radius.circular(radius + (14 - radius) * t),
    );
  }

  @override
  bool shouldReclip(_ReturnClip old) => true;
}

/// 在图片缩放层内部或视频画面上识别单指下拉，播放器控制条不参与。
class PullToClose extends StatefulWidget {
  const PullToClose({
    super.key,
    required this.child,
    this.enabled = true,
    this.tag,
    this.ratio = 1,
    this.onDragging,
  });

  final Widget child;
  final bool enabled;
  final Object? tag;
  final double ratio;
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
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.settle,
        curve: AppMotion.arrive,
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
                final route = ModalRoute.of(context);
                if (route is PreviewRoute) {
                  route._start(
                    widget.tag,
                    widget.ratio,
                    MediaQuery.sizeOf(context),
                  );
                  _distance = route._pull.value;
                }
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
