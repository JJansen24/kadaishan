import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'press_feedback.dart';

import '../core/app_haptics.dart';
import '../core/theme/app_theme.dart';

class GlassTabBar extends StatelessWidget {
  const GlassTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    required this.onProfile,
  });
  final int index;
  final ValueChanged<int> onChanged;
  final VoidCallback onProfile;

  static const items = [
    (Icons.style_outlined, Icons.style_rounded, '整理'),
    (Icons.photo_library_outlined, Icons.photo_library_rounded, '相似'),
    (Icons.explore_outlined, Icons.explore_rounded, '足迹'),
    (Icons.grid_view_outlined, Icons.grid_view_rounded, '相簿'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final height =
        64.0 +
        (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(0.0, 12.0);
    final edge = BorderSide(color: c.glassLine);
    final shadow = c.ink.withValues(alpha: context.isDark ? .05 : .11);
    Widget surface(ShapeBorder shape, Widget child) => Material(
      color: c.glass,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      elevation: 4,
      shadowColor: shadow,
      surfaceTintColor: Colors.transparent,
      child: child,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 5, 16, 6),
      child: SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: surface(
                StadiumBorder(side: edge),
                Padding(
                  padding: const EdgeInsets.all(5),
                  child: _tabs(context),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: height,
              child: surface(
                CircleBorder(side: edge),
                PressFeedback(
                  child: IconButton(
                    onPressed: onProfile,
                    tooltip: '我的',
                    icon: Icon(
                      Icons.account_circle_rounded,
                      size: 34,
                      color: c.ink,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabs(BuildContext context) {
    final c = context.c;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 300);
    return LayoutBuilder(
      builder: (context, box) {
        final slot = box.maxWidth / items.length;
        return Stack(
          fit: StackFit.expand,
          children: [
            // 所有标签共享同一枚指示器。连点时从当前坐标重新定向。
            TweenAnimationBuilder<double>(
              duration: duration,
              curve: const Cubic(.22, .82, .25, 1),
              tween: Tween(begin: index.toDouble(), end: index.toDouble()),
              builder: (context, position, child) {
                final travel = math.sin(
                  math.pi * (position - index).abs().clamp(0.0, 1.0),
                );
                return Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Transform.translate(
                    offset: Offset(position * slot, 0),
                    child: SizedBox(
                      width: slot,
                      height: box.maxHeight,
                      child: Center(
                        child: Transform.scale(
                          scaleX: 1 + .08 * travel,
                          scaleY: 1 - .07 * travel,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: Container(
                height: box.maxHeight,
                width: slot,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: context.isDark ? .20 : .30),
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
            ),
            Row(
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: Semantics(
                      selected: i == index,
                      button: true,
                      child: InkWell(
                        onTap: () {
                          if (index == i) return;
                          AppHaptics.select(context);
                          onChanged(i);
                        },
                        borderRadius: BorderRadius.circular(100),
                        highlightColor: c.accent.withValues(alpha: .09),
                        splashFactory: NoSplash.splashFactory,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              height: 26,
                              child: TweenAnimationBuilder<double>(
                                duration: duration,
                                curve: Curves.easeOutCubic,
                                tween: Tween(end: i == index ? 1.0 : 0.0),
                                builder: (context, t, _) {
                                  final pulse = i == index
                                      ? math.sin(t * math.pi)
                                      : 0.0;
                                  final tilt = switch (i) {
                                    0 => -.13,
                                    1 => .10,
                                    2 => .42,
                                    _ => 0.0,
                                  };
                                  return Transform.rotate(
                                    angle: pulse * tilt,
                                    child: Transform.scale(
                                      scale: 1 + .13 * pulse,
                                      child: Icon(
                                        t >= .45 ? items[i].$2 : items[i].$1,
                                        color: Color.lerp(
                                          c.ink2,
                                          c.accentDeep,
                                          t,
                                        ),
                                        size: 25,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 2),
                            AnimatedDefaultTextStyle(
                              duration: reduced
                                  ? Duration.zero
                                  : const Duration(milliseconds: 175),
                              style: TextStyle(
                                height: 1.15,
                                fontSize: 12,
                                color: i == index ? c.accentDeep : c.ink2,
                                fontWeight: i == index
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                              child: Text(items[i].$3, maxLines: 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
