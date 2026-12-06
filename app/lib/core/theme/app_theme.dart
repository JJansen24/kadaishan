import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';

/// 主题构建 —— 浅/深两套完整定义，不允许漏 token
class AppTheme {
  static ThemeData build(AppColors c) {
    final isDark = c.paper.computeLuminance() < 0.3;
    final base = isDark ? ThemeData.dark() : ThemeData.light();

    return base.copyWith(
      scaffoldBackgroundColor: c.paper,
      canvasColor: c.paper,
      colorScheme: ColorScheme.fromSeed(
        seedColor: c.accent,
        brightness: isDark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: c.accent,
        surface: c.paper,
        error: c.danger,
      ),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      extensions: [AppThemeExt(c)],
      textTheme: base.textTheme.apply(
        bodyColor: c.ink,
        displayColor: c.ink,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.ink,
        systemOverlayStyle: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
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
        fontSize: 38,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.2,
        height: 1.06,
        color: c.ink,
      );

  static TextStyle h1Small(AppColors c) => TextStyle(
        fontSize: 30,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.9,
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
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.5,
        letterSpacing: 0.2,
        color: c.ink2,
      );

  static TextStyle num(TextStyle base) => base.copyWith(
        fontFeatures: tnum,
        letterSpacing: -0.4,
      );
}
