import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'app_motion.dart';

/// 主题构建 —— 浅/深两套完整定义，不允许漏 token
class AppTheme {
  static ThemeData build(AppColors c) {
    final isDark = c.paper.computeLuminance() < 0.3;
    final base = isDark ? ThemeData.dark() : ThemeData.light();

    return base.copyWith(
      // Android 仅在系统确认返回后开始过渡，避免拖动时把整页缩成悬浮卡片。
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          ...base.pageTransitionsTheme.builders,
          TargetPlatform.android: const AppPageTransitions(),
        },
      ),
      scaffoldBackgroundColor: c.paper,
      canvasColor: c.paper,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: c.accent,
            brightness: isDark ? Brightness.dark : Brightness.light,
          ).copyWith(
            primary: c.accentDeep,
            onPrimary: isDark ? c.accentText : Colors.white,
            surface: c.paper,
            surfaceDim: isDark ? c.paper : null,
            surfaceBright: isDark ? const Color(0xFF373737) : null,
            surfaceContainerLowest: isDark ? c.paper : null,
            surfaceContainerLow: isDark ? c.paper2 : null,
            surfaceContainer: isDark ? c.glass : null,
            surfaceContainerHigh: isDark ? c.glass2 : null,
            surfaceContainerHighest: isDark ? const Color(0xFF333333) : null,
            onSurface: isDark ? c.ink : null,
            onSurfaceVariant: isDark ? c.ink2 : null,
            outline: isDark ? c.ink3 : null,
            outlineVariant: isDark ? const Color(0xFF404040) : null,
            surfaceTint: isDark ? Colors.transparent : null,
            error: c.danger,
          ),

      applyElevationOverlayColor: isDark
          ? false
          : base.applyElevationOverlayColor,
      dividerColor: isDark ? c.glassLine : base.dividerColor,
      extensions: [AppThemeExt(c)],
      textTheme: base.textTheme.apply(bodyColor: c.ink, displayColor: c.ink),
      sliderTheme: SliderThemeData(
        trackHeight: 4.5,
        activeTrackColor: c.accentDeep,
        inactiveTrackColor: c.ink.withValues(alpha: isDark ? 0.16 : 0.10),
        thumbColor: Colors.white,
        overlayColor: c.accent.withValues(alpha: 0.18),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 9,
          elevation: 2.5,
          pressedElevation: 4,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
        trackShape: const RoundedRectSliderTrackShape(),
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? c.raised : c.ink,
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        elevation: 6,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.popover,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shadowColor: c.shadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.rim),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.popover,
        surfaceTintColor: Colors.transparent,
        elevation: 14,
        shadowColor: c.shadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(26),
          side: BorderSide(color: c.rim),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.glass,
        modalBackgroundColor: c.sheet,
        modalBarrierColor: c.scrim,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: c.ink3.withValues(alpha: 0.35),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.ink,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
      ),
    );
  }
}

/// 语法糖：context.c 取颜色
extension ThemeCtx on BuildContext {
  AppColors get c => Theme.of(this).extension<AppThemeExt>()!.colors;
  double get sw => MediaQuery.sizeOf(this).width;
  double get sh => MediaQuery.sizeOf(this).height;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  TextTheme get t => Theme.of(this).textTheme;
}

/// 字体风格速查（数字一律等宽）
class AppText {
  static const tnum = [FontFeature.tabularFigures()];

  static TextStyle h1(AppColors c) => TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.85,
    height: 1.06,
    color: c.ink,
  );

  static TextStyle h1Small(AppColors c) => TextStyle(
    fontSize: 26,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.65,
    height: 1.06,
    color: c.ink,
  );

  static TextStyle region(AppColors c) => TextStyle(
    fontSize: 36,
    fontWeight: FontWeight.w800,
    letterSpacing: -1.3,
    height: 1.0,
    color: c.ink,
  );

  static TextStyle sub(AppColors c) => TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.5,
    letterSpacing: 0.2,
    color: c.ink2,
  );

  static TextStyle num(TextStyle base) =>
      base.copyWith(fontFeatures: tnum, letterSpacing: -0.4);
}
