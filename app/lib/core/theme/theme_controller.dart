import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'app_theme.dart';

/// 主题控制器：浅色 / 深色 / 跟随系统
/// 跟随系统时会监听系统深浅色变化并实时响应。
class ThemeController extends ChangeNotifier {
  ThemeController({ThemeMode initial = ThemeMode.light, this.store})
    : _mode = initial {
    final mode = store?.getString('theme_mode');
    _mode =
        ThemeMode.values.where((m) => m.name == mode).firstOrNull ?? initial;
    final color = store?.getInt('theme_accent');
    _accent =
        AppThemePresets.all.where((c) => c.toARGB32() == color).firstOrNull ??
        _accent;
  }

  final SharedPreferences? store;

  ThemeMode _mode;
  ThemeMode get mode => _mode;

  Color _accent = AppThemePresets.mint;
  Color get accent => _accent;

  void setMode(ThemeMode m) {
    if (_mode == m) return;
    _mode = m;
    store?.setString('theme_mode', m.name);
    notifyListeners();
  }

  void setAccent(Color c) {
    if (_accent == c) return;
    _accent = c;
    store?.setInt('theme_accent', c.toARGB32());
    notifyListeners();
  }

  /// 解析最终亮度（system 时取决于平台）
  Brightness resolve(Brightness platform) {
    switch (_mode) {
      case ThemeMode.light:
        return Brightness.light;
      case ThemeMode.dark:
        return Brightness.dark;
      case ThemeMode.system:
        return platform;
    }
  }

  ThemeData themeFor(Brightness platform) {
    final dark = resolve(platform) == Brightness.dark;
    final base = dark ? AppColors.dark : AppColors.light;
    return AppTheme.build(base.copyWithAccent(_accent));
  }
}

/// 可选主题色（设置页色卡）
class AppThemePresets {
  static const mint = Color(0xFF6CE0B4);
  static const orange = Color(0xFFF2994A);
  static const blue = Color(0xFF6C8CFF);
  static const rose = Color(0xFFE8536A);

  static const all = <Color>[mint, orange, blue, rose];
  static const names = <String>['薄荷绿', '暖橙', '雾蓝', '玫瑰'];
}
