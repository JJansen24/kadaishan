import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// 统一的轻量表面，无需为列表中每一项重复采样背景。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.radius = AppRadius.group,
    this.padding = EdgeInsets.zero,

    this.tint,
    this.border = true,
    this.onTap,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  final Color? tint;
  final bool border;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final r = BorderRadius.circular(radius);

    final content = Padding(padding: padding, child: child);
    final shape = RoundedSuperellipseBorder(
      borderRadius: r,
      side: border ? BorderSide(color: c.glassLine) : BorderSide.none,
    );
    if (onTap == null) {
      return DecoratedBox(
        decoration: ShapeDecoration(color: tint ?? c.glass, shape: shape),
        child: content,
      );
    }
    return Material(
      color: tint ?? c.glass,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

class PaperBackground extends StatelessWidget {
  const PaperBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.paper,
        gradient: context.isDark
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    Colors.white.withValues(alpha: .38),
                    c.paper,
                  ),
                  c.paper,
                  c.paper2,
                ],
                stops: const [0, 0.40, 1],
              ),
      ),
      child: child,
    );
  }
}

/// 大标题 + 副标题 + 右侧动作
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.trailing,
    this.small = false,
  });

  final String title;
  final String? subtitle;
  final bool? badge;
  final Widget? trailing;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: small ? AppText.h1Small(c) : AppText.h1(c),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (badge == true) ...[
                      const SizedBox(width: 9),
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: c.accent,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: c.accentDeep.withValues(alpha: 0.45),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: c.accentText,
                        ),
                      ),
                    ],
                  ],
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 8),
                  Text(subtitle!, style: AppText.sub(c)),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    );
  }
}

/// 圆形玻璃图标按钮
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    this.icon,
    this.child,
    this.size = 42,
    this.tooltip,
    this.iconSize = 20,
    this.onTap,
  }) : assert(icon != null || child != null);

  final IconData? icon;
  final Widget? child;
  final double size;
  final double iconSize;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return _PressScale(
      enabled: onTap != null,
      child: IconButton(
        onPressed: onTap,
        tooltip: tooltip,
        icon: child ?? Icon(icon, size: iconSize),
        style: IconButton.styleFrom(
          minimumSize: Size.square(size),
          fixedSize: Size.square(size),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: c.glass,
          foregroundColor: c.ink,
          disabledBackgroundColor: c.glass2,
          side: BorderSide(color: c.glassLine),
        ),
      ),
    );
  }
}

class _PressScale extends StatefulWidget {
  const _PressScale({required this.child, required this.enabled});
  final Widget child;
  final bool enabled;

  @override
  State<_PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<_PressScale> {
  bool pressed = false;
  void change(bool active) {
    if (pressed != active) setState(() => pressed = active);
  }

  @override
  Widget build(BuildContext context) {
    final active =
        pressed && widget.enabled && !MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: (_) => change(true),
      onPointerCancel: (_) => change(false),
      onPointerUp: (_) => change(false),
      child: AnimatedScale(
        scale: active ? .92 : 1,
        curve: Curves.easeOutCubic,
        duration: Duration(milliseconds: active ? 80 : 180),
        child: widget.child,
      ),
    );
  }
}
