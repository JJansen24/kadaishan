import 'package:material_ui/material_ui.dart';

/// 大幅位移保留完整的减速段。反向播放时从 1 走到 0，不能照搬入场曲线。
abstract final class AppMotion {
  static const panelIn = Duration(milliseconds: 390);
  static const panelOut = Duration(milliseconds: 310);
  static const settle = Duration(milliseconds: 250);
  static const menu = Duration(milliseconds: 280);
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
    if (route.isFirst || MediaQuery.disableAnimationsOf(context)) return child;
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
