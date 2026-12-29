import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'press_feedback.dart';

import '../core/app_haptics.dart';
import '../core/theme/app_motion.dart';

import 'drag_dismiss.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';

export 'app_toast.dart';

/// 统一箭头方向
enum AppChevronDirection { down, up, left, right }

/// 全站统一的精致圆头细描边箭头，替代混杂的原生 Material 箭头与文本符号。
class AppChevron extends StatelessWidget {
  const AppChevron({
    super.key,
    this.direction = AppChevronDirection.right,
    this.size = 16,
    this.color,
    this.strokeWidth = 1.9,
  });

  final AppChevronDirection direction;
  final double size;
  final Color? color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final effectiveColor =
        color ?? IconTheme.of(context).color ?? context.c.ink2;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _ChevronPainter(
          direction: direction,
          color: effectiveColor,
          strokeWidth: strokeWidth,
        ),
      ),
    );
  }
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter({
    required this.direction,
    required this.color,
    required this.strokeWidth,
  });

  final AppChevronDirection direction;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final w = size.width;
    final h = size.height;
    final path = Path();
    switch (direction) {
      case AppChevronDirection.down:
        path
          ..moveTo(w * 0.24, h * 0.37)
          ..lineTo(w * 0.50, h * 0.65)
          ..lineTo(w * 0.76, h * 0.37);
      case AppChevronDirection.up:
        path
          ..moveTo(w * 0.24, h * 0.63)
          ..lineTo(w * 0.50, h * 0.35)
          ..lineTo(w * 0.76, h * 0.63);
      case AppChevronDirection.right:
        path
          ..moveTo(w * 0.37, h * 0.24)
          ..lineTo(w * 0.65, h * 0.50)
          ..lineTo(w * 0.37, h * 0.76);
      case AppChevronDirection.left:
        path
          ..moveTo(w * 0.63, h * 0.24)
          ..lineTo(w * 0.35, h * 0.50)
          ..lineTo(w * 0.63, h * 0.76);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ChevronPainter oldDelegate) =>
      oldDelegate.direction != direction ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// 统一弹出菜单选项数据模型
class AppMenuOption<T> {
  const AppMenuOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
    this.selected = false,
    this.enabled = true,
    this.destructive = false,
  });

  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;
  final bool selected;
  final bool enabled;
  final bool destructive;
}

/// 锚定在触发元素下方的高质感悬浮玻璃下拉菜单（替代原生 PopupMenuButton）。
Future<T?> showAppPopoverMenu<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required List<AppMenuOption<T>> options,
  double minWidth = 168,
  double maxWidth = 248,
  bool alignRight = false,
}) async {
  final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  final overlay =
      Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || overlay == null) return null;

  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final anchorRect = topLeft & box.size;
  final screen = overlay.size;
  final padding = MediaQuery.paddingOf(context);

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: context.isDark
        ? Colors.black45
        : Colors.black.withValues(alpha: 0.08),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.menu,
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (dialogCtx, animation, _) {
      final curved = animation.drive(CurveTween(curve: AppMotion.travel));
      final menuWidth = math
          .min(maxWidth, screen.width - 28)
          .clamp(minWidth, maxWidth);
      final estHeight = options.length * 46.0 + 14.0;

      double left = alignRight ? anchorRect.right - menuWidth : anchorRect.left;
      left = left.clamp(14.0, math.max(14.0, screen.width - menuWidth - 14.0));

      final spaceBelow =
          screen.height - padding.bottom - anchorRect.bottom - 14;
      final openUpward =
          spaceBelow < estHeight && anchorRect.top - padding.top > spaceBelow;
      final top = openUpward
          ? math.max(padding.top + 10.0, anchorRect.top - estHeight - 8)
          : math.min(
              anchorRect.bottom + 8,
              math.max(
                padding.top + 10.0,
                screen.height - padding.bottom - estHeight - 10,
              ),
            );

      final alignX = alignRight ? 1.0 : -1.0;
      final alignY = openUpward ? 1.0 : -1.0;

      return Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: FadeTransition(
              opacity: animation.drive(CurveTween(curve: AppMotion.blend)),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
                alignment: Alignment(alignX, alignY),
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(0, openUpward ? 0.06 : -0.06),
                    end: Offset.zero,
                  ).animate(curved),
                  child: DragDismiss(
                    child: _AppPopoverMenuSurface<T>(
                      width: menuWidth,
                      options: options,
                      onPick: (value) => Navigator.of(dialogCtx).pop(value),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _AppPopoverMenuSurface<T> extends StatelessWidget {
  const _AppPopoverMenuSurface({
    required this.width,
    required this.options,
    required this.onPick,
  });

  final double width;
  final List<AppMenuOption<T>> options;
  final ValueChanged<T> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return Material(
      color: Colors.transparent,
      child: Container(
        width: width,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: dark ? c.popover : Colors.white.withValues(alpha: 0.97),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: dark ? c.rim : c.ink.withValues(alpha: 0.08),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.25 : 0.05),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final opt in options) _buildOption(context, opt, c, dark),
          ],
        ),
      ),
    );
  }

  Widget _buildOption(
    BuildContext context,
    AppMenuOption<T> opt,
    AppColors c,
    bool dark,
  ) {
    final activeBg = opt.destructive
        ? c.danger.withValues(alpha: dark ? 0.16 : 0.09)
        : c.accent.withValues(alpha: dark ? 0.20 : 0.24);
    final textColor = !opt.enabled
        ? c.ink3.withValues(alpha: 0.5)
        : opt.destructive
        ? c.danger
        : opt.selected
        ? (dark ? c.accent : c.accentDeep)
        : c.ink;
    final iconColor = !opt.enabled
        ? c.ink3.withValues(alpha: 0.5)
        : opt.destructive
        ? c.danger
        : opt.selected
        ? (dark ? c.accent : c.accentDeep)
        : c.ink2;

    return Material(
      color: opt.selected ? activeBg : Colors.transparent,
      borderRadius: BorderRadius.circular(13),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: opt.enabled ? () => onPick(opt.value) : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              if (opt.icon != null) ...[
                Icon(opt.icon, size: 18, color: iconColor),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      opt.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: opt.selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    if (opt.subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          opt.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.ink3),
                        ),
                      ),
                  ],
                ),
              ),
              if (opt.selected) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.check_rounded,
                  size: 17,
                  color: dark ? c.accent : c.accentDeep,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 通用锚点下拉按钮，提供展开态动画（箭头自动旋转）与统一弹窗体验。
class AppDropdown<T> extends StatefulWidget {
  const AppDropdown({
    super.key,
    required this.options,
    required this.onSelected,
    required this.builder,
    this.tooltip,
    this.minWidth = 168,
    this.maxWidth = 248,
    this.alignRight = false,
  });

  final List<AppMenuOption<T>> options;
  final ValueChanged<T> onSelected;
  final Widget Function(BuildContext context, bool isOpen) builder;
  final String? tooltip;
  final double minWidth;
  final double maxWidth;
  final bool alignRight;

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

class _AppDropdownState<T> extends State<AppDropdown<T>> {
  final _anchorKey = GlobalKey();
  bool _open = false;

  Future<void> _toggle() async {
    if (_open) return;
    AppHaptics.select(context);
    setState(() => _open = true);
    final result = await showAppPopoverMenu<T>(
      context: context,
      anchorKey: _anchorKey,
      options: widget.options,
      minWidth: widget.minWidth,
      maxWidth: widget.maxWidth,
      alignRight: widget.alignRight,
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (result != null) {
      AppHaptics.select(context);
      widget.onSelected(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget child = GestureDetector(
      key: _anchorKey,
      behavior: HitTestBehavior.opaque,
      onTap: _toggle,
      child: PressFeedback(scale: .955, child: widget.builder(context, _open)),
    );
    if (widget.tooltip != null) {
      child = Tooltip(message: widget.tooltip!, child: child);
    }
    return Semantics(button: true, label: widget.tooltip, child: child);
  }
}

/// 大标题下拉触发器（用于「足迹/地图/往年」「相簿」页面顶部标题切换）。
class AppTitleDropdown<T> extends StatelessWidget {
  const AppTitleDropdown({
    super.key,
    required this.title,
    required this.options,
    required this.onSelected,
    this.tooltip,
    this.fontSize = 31,
  });

  final String title;
  final List<AppMenuOption<T>> options;
  final ValueChanged<T> onSelected;
  final String? tooltip;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return AppDropdown<T>(
      tooltip: tooltip,
      options: options,
      onSelected: onSelected,
      minWidth: 164,
      builder: (_, isOpen) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.h1Small(c).copyWith(
                fontSize: fontSize,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
          ),
          const SizedBox(width: 8),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 25,
            height: 25,
            decoration: BoxDecoration(
              color: isOpen
                  ? c.accent
                  : (dark ? c.glass2 : c.ink.withValues(alpha: 0.90)),
              shape: BoxShape.circle,
              border: Border.all(
                color: dark ? c.glassLine : Colors.transparent,
              ),
            ),
            alignment: Alignment.center,
            child: AnimatedRotation(
              turns: isOpen ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: AppChevron(
                direction: AppChevronDirection.down,
                size: 13,
                strokeWidth: 2.1,
                color: isOpen ? c.accentText : (dark ? c.ink : Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 胶囊风格下拉触发器（用于筛选条、时间范围、排序方式等）。
class AppPillDropdown<T> extends StatelessWidget {
  const AppPillDropdown({
    super.key,
    required this.label,
    required this.options,
    required this.onSelected,
    this.tooltip,
    this.highlighted = false,
    this.compact = false,
    this.alignRight = false,
    this.minWidth = 156,
  });

  final String label;
  final List<AppMenuOption<T>> options;
  final ValueChanged<T> onSelected;
  final String? tooltip;
  final bool highlighted;
  final bool compact;
  final bool alignRight;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return AppDropdown<T>(
      tooltip: tooltip,
      options: options,
      onSelected: onSelected,
      alignRight: alignRight,
      minWidth: minWidth,
      builder: (_, isOpen) {
        final active = highlighted || isOpen;
        final bg = active
            ? c.accent.withValues(alpha: dark ? 0.20 : 0.24)
            : (dark ? c.popover : c.paper2);
        final fg = active ? (dark ? c.accent : c.accentDeep) : c.ink2;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: compact ? 5 : 7,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: active
                  ? (dark ? c.accent : c.accentDeep).withValues(alpha: 0.36)
                  : c.glassLine,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 12.5 : 13,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: isOpen ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: AppChevron(
                  direction: AppChevronDirection.down,
                  size: 13,
                  strokeWidth: 2.0,
                  color: fg,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 圆形玻璃图标下拉触发器（用于顶部右上角「更多选项」）。
class AppIconDropdown<T> extends StatelessWidget {
  const AppIconDropdown({
    super.key,
    required this.icon,
    required this.options,
    required this.onSelected,
    this.tooltip,
    this.size = 38,
  });

  final IconData icon;
  final List<AppMenuOption<T>> options;
  final ValueChanged<T> onSelected;
  final String? tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return AppDropdown<T>(
      tooltip: tooltip,
      options: options,
      onSelected: onSelected,
      alignRight: true,
      minWidth: 184,
      builder: (_, isOpen) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: isOpen
              ? c.accent.withValues(alpha: dark ? 0.22 : 0.30)
              : c.glass.withValues(alpha: 0.90),
          shape: BoxShape.circle,
          border: Border.all(
            color: isOpen ? c.accentDeep.withValues(alpha: 0.45) : c.glassLine,
          ),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          size: 20,
          color: isOpen ? (dark ? c.accent : c.accentDeep) : c.ink,
        ),
      ),
    );
  }
}

/// 悬浮圆角玻璃底部选择面板（替代原生 showModalBottomSheet + ListTile）。
Future<T?> showAppActionSheet<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required List<AppMenuOption<T>> options,
  String cancelLabel = '取消',
}) {
  return showAppSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: context.c.scrim,
    builder: (sheetCtx) {
      final c = sheetCtx.c;
      final dark = sheetCtx.isDark;
      return SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          decoration: BoxDecoration(
            color: dark ? c.sheet : c.glass,
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: c.rim),
            boxShadow: [
              BoxShadow(
                color: c.shadow,
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.ink3.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.h1Small(c).copyWith(fontSize: 19),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(subtitle, style: AppText.sub(c)),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: dark ? c.popover : c.paper2,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: c.glassLine),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < options.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                          color: c.glassLine,
                        ),
                      _SheetOptionTile<T>(
                        option: options[i],
                        dark: dark,
                        onTap: () {
                          AppHaptics.select(sheetCtx);
                          Navigator.pop(sheetCtx, options[i].value);
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: dark ? c.popover : c.paper2,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.pop(sheetCtx),
                  child: SizedBox(
                    height: 46,
                    child: Center(
                      child: Text(
                        cancelLabel,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: c.ink2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _SheetOptionTile<T> extends StatelessWidget {
  const _SheetOptionTile({
    required this.option,
    required this.dark,
    required this.onTap,
  });

  final AppMenuOption<T> option;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final activeColor = option.destructive
        ? c.danger
        : (dark ? c.accent : c.accentDeep);
    return Material(
      color: option.selected
          ? c.accent.withValues(alpha: dark ? 0.14 : 0.18)
          : Colors.transparent,
      child: InkWell(
        onTap: option.enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              if (option.icon != null) ...[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: option.selected
                        ? activeColor.withValues(alpha: 0.16)
                        : (dark ? c.raised : c.glass),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    option.icon,
                    size: 18,
                    color: option.selected || option.destructive
                        ? activeColor
                        : c.ink2,
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      option.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: option.selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: option.destructive
                            ? c.danger
                            : option.selected
                            ? activeColor
                            : c.ink,
                      ),
                    ),
                    if (option.subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          option.subtitle!,
                          style: TextStyle(fontSize: 12, color: c.ink3),
                        ),
                      ),
                  ],
                ),
              ),
              if (option.selected)
                Icon(Icons.check_rounded, size: 20, color: activeColor),
            ],
          ),
        ),
      ),
    );
  }
}

/// 统一克制编辑风确认弹窗（左对齐紧凑排版，摒弃突兀的大圆盘警告图标）。
Future<bool?> showAppConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  IconData? icon,
  String cancelLabel = '取消',
  required String confirmLabel,
  bool destructive = false,
}) {
  return showDialog<bool>(
    context: context,
    animationStyle: AppMotion.dialog(context),
    barrierColor: context.isDark ? context.c.scrim : Colors.black45,
    builder: (ctx) {
      final c = ctx.c;
      final dark = ctx.isDark;
      final accentTone = destructive ? c.danger : c.accentDeep;
      final confirmBg = destructive
          ? (dark ? c.danger.withValues(alpha: 0.16) : c.danger)
          : c.accent;
      final confirmFg = destructive
          ? (dark ? c.danger : Colors.white)
          : c.accentText;
      final confirmBorder = destructive && dark
          ? BorderSide(color: c.danger.withValues(alpha: 0.35))
          : BorderSide.none;

      return DragDismiss(
        child: Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28),
          child: Container(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            decoration: BoxDecoration(
              color: c.popover,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: c.rim),
              boxShadow: [
                BoxShadow(
                  color: c.shadow.withValues(alpha: dark ? 0.55 : 0.22),
                  blurRadius: 30,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 20, color: accentTone),
                      const SizedBox(width: 9),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        style: AppText.h1Small(c).copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  message,
                  style: AppText.sub(c)
                      .copyWith(fontSize: 14, height: 1.55, color: c.ink2),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: PressFeedback(
                        scale: .965,
                        child: Material(
                          color: c.raised,
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(false),
                            child: SizedBox(
                              height: 44,
                              child: Center(
                                child: Text(
                                  cancelLabel,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.ink2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PressFeedback(
                        scale: .965,
                        child: Material(
                          color: confirmBg,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: confirmBorder,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(true),
                            child: SizedBox(
                              height: 44,
                              child: Center(
                                child: Text(
                                  confirmLabel,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: confirmFg,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 统一苹果风轻盈弹性胶囊开关（替代 Android 上粗笨的原生 Switch.adaptive）。
class AppSwitch extends StatelessWidget {
  const AppSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return Semantics(
      toggled: value,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          AppHaptics.select(context);
          onChanged(!value);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: 48,
            height: 28,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              color: value
                  ? (dark ? c.accent : c.accentDeep)
                  : (dark
                        ? Colors.white.withValues(alpha: 0.16)
                        : c.ink.withValues(alpha: 0.14)),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: value && dark ? c.accentText : Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.18),
                      blurRadius: 4,
                      offset: const Offset(0, 1.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一胶囊筛选标签（替代原生 ChoiceChip）。
class AppPillChip extends StatelessWidget {
  const AppPillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return Semantics(
      selected: selected,
      button: true,
      child: PressFeedback(
        scale: .96,
        child: Material(
          color: selected ? (dark ? c.accent : c.ink) : c.glass,
          shape: StadiumBorder(
            side: BorderSide(
              color: selected ? Colors.transparent : c.glassLine,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              if (!selected) AppHaptics.select(context);
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? (dark ? c.accentText : c.paper) : c.ink2,
                    fontFeatures: AppText.tnum,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
