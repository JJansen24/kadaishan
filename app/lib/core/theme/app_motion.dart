import 'package:material_ui/material_ui.dart';

/// 大幅位移保留完整的减速段。反向播放时从 1 走到 0，不能照搬入场曲线。
abstract final class AppMotion {
  static const panelIn = Duration(milliseconds: 390);
  static const panelOut = Duration(milliseconds: 310);
  static const settle = Duration(milliseconds: 250);
  static const menu = Duration(milliseconds: 280);
  // 松开时只越过原尺寸约 0.6%，避免小按钮放大得像弹簧。
  static const release = Cubic(.19, 1.42, .4, 1);
  static const arrive = Cubic(.20, .74, .24, 1);
  static const leave = Cubic(.28, .04, .52, 1);
  static const travel = Cubic(.30, .08, .39, 1);
  static const blend = Cubic(.32, .04, .44, 1);

  static const sheet = AnimationStyle(
    duration: panelIn,
    reverseDuration: panelOut,
    curve: arrive,
    reverseCurve: leave,
  );

  static AnimationStyle dialog(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: menu, curve: blend, reverseCurve: leave);

  static Widget presentPanel(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondary,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return SlideTransition(
      position: animation.drive(
        Tween(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).chain(CurveTween(curve: travel)),
      ),
      child: child,
    );
  }
}

/// 只让弹层正下方的页面后退，预览、菜单、系统返回手势不触发。
/// 直接跟随原生弹层进度，手动下拉、打断和取消都沿用同一时钟。
class PanelDepthObserver extends NavigatorObserver {
  static const settingsName = '/settings-panel';
  final _layers = Expando<ValueNotifier<Animation<double>?>>();
  ValueNotifier<Animation<double>?> _layer(Route<dynamic> page) =>
      _layers[page] ??= ValueNotifier(null);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute is! PageRoute ||
        route is! ModalRoute ||
        (route is! ModalBottomSheetRoute &&
            route.settings.name != settingsName)) {
      return;
    }
    final layer = _layer(previousRoute);
    final animation = route.animation;
    layer.value = animation;
    route.completed.then((_) {
      if (layer.value == animation) layer.value = null;
    });
  }

  Widget behind(PageRoute<dynamic> page, Widget body) {
    return ValueListenableBuilder<Animation<double>?>(
      valueListenable: _layer(page),
      child: body,
      builder: (_, animation, child) => AnimatedBuilder(
        animation: animation ?? kAlwaysDismissedAnimation,
        child: child,
        builder: (_, content) {
          final t = (animation?.value ?? 0.0).clamp(0.0, 1.0);
          return ColoredBox(
            color: Colors.black,
            child: Transform.scale(
              scale: 1 - .028 * t,
              child: ClipRRect(
                clipBehavior: t == 0 ? Clip.none : Clip.antiAlias,
                borderRadius: BorderRadius.circular(24 * t),
                child: content,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 只在系统确认导航后移动整页。底层保持原位，避免对照片做全屏透明度合成。
class AppPageTransitions extends PageTransitionsBuilder {
  const AppPageTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 360);
  @override
  Duration get reverseTransitionDuration => AppMotion.panelOut;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final depth = route.navigator?.widget.observers
        .whereType<PanelDepthObserver>()
        .firstOrNull;
    if (depth != null && route.opaque) child = depth.behind(route, child);
    if (route.isFirst) return child;
    if (route.fullscreenDialog) {
      return AppMotion.presentPanel(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return SlideTransition(
      textDirection: Directionality.of(context),
      position: animation.drive(
        Tween(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).chain(CurveTween(curve: AppMotion.travel)),
      ),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          // 仅对页边的一小条做明暗过渡，避免全屏模糊和离屏合成。
          const PositionedDirectional(
            top: 0,
            bottom: 0,
            start: -18,
            width: 18,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [Color(0x00000000), Color(0x20000000)],
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
