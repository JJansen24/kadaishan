import 'package:material_ui/material_ui.dart';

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
  Color get positive => paper.computeLuminance() < .3
      ? const Color(0xFF57D998)
      : const Color(0xFF119763);
  Color get favorite => const Color(0xFFE65389);
  final Color shadow;

  // Keep the OLED canvas black. Sheets, floating menus, and their controls
  // each have a distinct opaque surface even above photos and map tiles.
  bool get _dark => paper.computeLuminance() < .3;
  Color get sheet => _dark ? const Color(0xff1c1c1c) : paper;
  Color get popover => _dark ? const Color(0xff2b2b2b) : glass;
  Color get raised => _dark ? const Color(0xff393939) : paper2;
  Color get rim => _dark ? const Color(0x38ffffff) : glassLine;
  Color get scrim => _dark ? const Color(0xa6000000) : Colors.black38;
  RoundedRectangleBorder sheetShape(double radius) => RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(radius.clamp(32.0, 36.0)),
    ),
    side: _dark ? BorderSide(color: rim, width: .8) : BorderSide.none,
  );

  static const light = AppColors(
    paper: Color(0xFFF2F2F7),
    paper2: Color(0xFFE9E9EF),
    ink: Color(0xFF191A1F),
    ink2: Color(0xBF_191A1F),
    ink3: Color(0x99_191A1F),
    glass: Color(0xFF_FFFFFF),
    glass2: Color(0xE6_FFFFFF),
    glassLine: Color(0x13_191A1F),
    accent: Color(0xFF6CE0B4),
    accentDeep: Color(0xFF087B56),
    accentText: Color(0xFF03241A),
    danger: Color(0xFFD34D55),
    shadow: Color(0x35_13141A),
  );

  static const dark = AppColors(
    paper: Colors.black,
    paper2: Color(0xFF121212),
    ink: Color(0xFFF5F5F5),
    ink2: Color(0xFFBCBCBC),
    ink3: Color(0xFF969696),
    glass: Color(0xFF1C1C1C),
    glass2: Color(0xFF292929),
    glassLine: Color(0x1FFFFFFF),
    accent: Color(0xFF6CE0B4),
    accentDeep: Color(0xFF6CE0B4),
    accentText: Colors.black,
    danger: Color(0xFFFF6565),
    shadow: Color(0xBF000000),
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
    accentDeep: paper.computeLuminance() < 0.3
        ? accent
        : Color.lerp(accent, const Color(0xFF002920), 0.60)!,
    accentText: accentText,
    danger: danger,
    shadow: shadow,
  );
}

/// 圆角
class AppRadius {
  static const card = 24.0;
  static const group = 20.0;
  static const row = 16.0;
  static const chip = 999.0;
  static const tabbar = 24.0;
}

/// 间距
class AppSpace {
  static const pageH = 18.0;
  static const section = 24.0;
  static const item = 10.0;
}

/// 动效时长
class AppDuration {
  static const cardFly = Duration(milliseconds: 170);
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
  AppThemeExt copyWith({AppColors? colors}) =>
      AppThemeExt(colors ?? this.colors);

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
