import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/device_profile.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// 玻璃浮层 —— 全 App 质感的核心
/// 用 BackdropFilter 做真实模糊 + 半透明面 + 1px 高光边。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.radius = AppRadius.group,
    this.padding = EdgeInsets.zero,
    this.blur = 30,
    this.tint,
    this.border = true,
    this.onTap,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double blur;
  final Color? tint;
  final bool border;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final r = BorderRadius.circular(radius);

    final face = tint ?? c.glass;
    final deco = BoxDecoration(
      color: DeviceProfile.lightweightGlass ? face.withValues(alpha: 0.92) : face,
      borderRadius: r,
      border: border ? Border.all(color: c.glassLine, width: 1) : null,
    );

    Widget content = ClipRRect(
      borderRadius: r,
      child: DeviceProfile.lightweightGlass
          ? Container(padding: padding, decoration: deco, child: child)
          : BackdropFilter(
              filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
              child: Container(padding: padding, decoration: deco, child: child),
            ),
    );

    if (onTap != null) {
      content = GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: content);
    }
    return content;
  }
}

/// 页面背景：暖纸底 + 极淡品牌色晕染 + 细噪点
/// 注意浓度控制在 0.07~0.13，过重会显脏。
class PaperBackground extends StatelessWidget {
  const PaperBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: const Alignment(-0.3, -1),
          end: const Alignment(0.2, 1),
          colors: [c.paper, c.paper2],
        ),
      ),
      child: Stack(
        children: [
          // 右上品牌色晕
          Positioned(
            right: -context.sw * 0.35,
            top: -context.sw * 0.28,
            child: _Glow(color: c.accent, size: context.sw * 0.95, opacity: 0.13),
          ),
          // 底部弱晕
          Positioned(
            left: -context.sw * 0.2,
            bottom: -context.sw * 0.4,
            child: _Glow(color: c.accent, size: context.sw * 0.8, opacity: 0.07),
          ),
          Positioned.fill(child: child),
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size, required this.opacity});
  final Color color;
  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [color.withValues(alpha: opacity), color.withValues(alpha: 0)],
          ),
        ),
      ),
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
                        child: Icon(Icons.check_rounded, size: 15, color: c.accentText),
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
    required this.icon,
    this.size = 38,
    this.iconSize = 17,
    this.onTap,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GlassCard(
      radius: size / 2,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Icon(icon, size: iconSize, color: c.ink2),
      ),
    );
  }
}
