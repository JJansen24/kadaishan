import 'package:flutter/material.dart';

/// 设计令牌 —— 与 design/视觉规范.md 一一对应
/// 任何颜色/间距都不允许硬编码在页面里，必须从这里取。
class AppColors {
  const AppColors({
    required this.paper,
    required this.paper2,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.glass,
    required this.glass2,
    required this.glassLine,
    required this.accent,
    required this.accentDeep,
    required this.accentText,
    required this.danger,
    required this.shadow,
  });

  final Color paper;
  final Color paper2;
  final Color ink;
  final Color ink2;
  final Color ink3;
  final Color glass;
  final Color glass2;
  final Color glassLine;

  /// 品牌强调色（由 ThemeController 注入，默认薄荷绿）
  final Color accent;
  final Color accentDeep;
  final Color accentText;
  final Color danger;
  final Color shadow;

  static const light = AppColors(
    paper: Color(0xFFF1EEE7),
    paper2: Color(0xFFE9E6DD),
    ink: Color(0xFF1B2A24),
    ink2: Color(0xA8_1B2A24),
    ink3: Color(0x75_1B2A24),
    glass: Color(0x9E_FFFFFF),
    glass2: Color(0x6B_FFFFFF),
    glassLine: Color(0xD9_FFFFFF),
    accent: Color(0xFF39CE8F),
    accentDeep: Color(0xFF12A46F),
    accentText: Color(0xFF03241A),
    danger: Color(0xFFE8536A),
    shadow: Color(0x4D_1E3228),
  );

  static const dark = AppColors(
    paper: Color(0xFF14171A),
    paper2: Color(0xFF0D1012),
    ink: Color(0xFFF2F5F3),
    ink2: Color(0xBD_F2F5F3),
    ink3: Color(0x80_F2F5F3),
    glass: Color(0x8C_282E2C),
    glass2: Color(0x59_282E2C),
    glassLine: Color(0x1F_FFFFFF),
    accent: Color(0xFF39CE8F),
    accentDeep: Color(0xFF39CE8F),
    accentText: Color(0xFF03241A),
    danger: Color(0xFFE8536A),
    shadow: Color(0xBF_000000),
  );

  AppColors copyWithAccent(Color accent) => AppColors(
        paper: paper,
        paper2: paper2,
        ink: ink,
        ink2: ink2,
        ink3: ink3,
        glass: glass,
        glass2: glass2,
        glassLine: glassLine,
        accent: accent,
        accentDeep: Color.lerp(accent, const Color(0xFF000000), 0.22)!,
        accentText: accentText,
        danger: danger,
        shadow: shadow,
      );
}

/// 圆角
class AppRadius {
  static const card = 28.0;
  static const group = 26.0;
  static const row = 20.0;
  static const chip = 999.0;
  static const tabbar = 24.0;
}

/// 间距
class AppSpace {
  static const pageH = 26.0;
  static const section = 24.0;
  static const item = 10.0;

  /// 页面底部为浮动 tabbar 预留的空间（tabbar 高 72 + 距底 22 + 余量 10）
  static const tabbarReserve = 104.0;

  /// 页面内容与 tabbar 之间的视觉间距。
  /// ⚠️ 早期用 14，结果整理页的 72px 大按钮被 tabbar 压住一半。
  static const tabbarGap = 96.0;
}

/// 动效时长
class AppDuration {
  static const cardFly = Duration(milliseconds: 220);
  static const cardSpring = Duration(milliseconds: 320);
  static const page = Duration(milliseconds: 260);
  static const overlay = Duration(milliseconds: 180);
  static const number = Duration(milliseconds: 400);
}

/// 主题扩展：让 AppColors 能挂到 ThemeData 上
class AppThemeExt extends ThemeExtension<AppThemeExt> {
  const AppThemeExt(this.colors);
  final AppColors colors;

  @override
  AppThemeExt copyWith({AppColors? colors}) => AppThemeExt(colors ?? this.colors);

  @override
  AppThemeExt lerp(ThemeExtension<AppThemeExt>? other, double t) {
    if (other is! AppThemeExt) return this;
    return AppThemeExt(
      AppColors(
        paper: Color.lerp(colors.paper, other.colors.paper, t)!,
        paper2: Color.lerp(colors.paper2, other.colors.paper2, t)!,
        ink: Color.lerp(colors.ink, other.colors.ink, t)!,
        ink2: Color.lerp(colors.ink2, other.colors.ink2, t)!,
        ink3: Color.lerp(colors.ink3, other.colors.ink3, t)!,
        glass: Color.lerp(colors.glass, other.colors.glass, t)!,
        glass2: Color.lerp(colors.glass2, other.colors.glass2, t)!,
        glassLine: Color.lerp(colors.glassLine, other.colors.glassLine, t)!,
        accent: Color.lerp(colors.accent, other.colors.accent, t)!,
        accentDeep: Color.lerp(colors.accentDeep, other.colors.accentDeep, t)!,
        accentText: Color.lerp(colors.accentText, other.colors.accentText, t)!,
        danger: Color.lerp(colors.danger, other.colors.danger, t)!,
        shadow: Color.lerp(colors.shadow, other.colors.shadow, t)!,
      ),
    );
  }
}
