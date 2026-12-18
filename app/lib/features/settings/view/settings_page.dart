import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../widgets/glass.dart';
import '../../../data/services/media_permission_service.dart';

import 'package:shared_preferences/shared_preferences.dart';

/// 设置 —— 模态页（不占 tabbar，带返回）
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.theme});
  final ThemeController theme;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _permission = const MediaPermissionService().current();
  final _preferences = SharedPreferences.getInstance();

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = widget.theme;

    return Scaffold(
      backgroundColor: c.paper,
      body: PaperBackground(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: t,
            builder: (context, _) {
              final cc = context.c;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.pageH,
                    ),
                    child: Row(
                      children: [
                        GlassIconButton(
                          icon: Icons.arrow_back_ios_new_rounded,
                          onTap: () => Navigator.of(context).pop(),
                        ),
                        const SizedBox(width: 14),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('设置', style: AppText.h1Small(cc)),
                            const SizedBox(height: 5),
                            Text('外观 · 整理偏好 · 隐私', style: AppText.sub(cc)),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.pageH,
                      ),
                      children: [
                        // 外观
                        _Row(
                          title: '外观',
                          subtitle: '跟随系统时随系统深浅色自动切换',
                          child: const SizedBox.shrink(),
                        ),
                        const SizedBox(height: 8),
                        GlassCard(
                          radius: AppRadius.row,
                          padding: const EdgeInsets.all(4),
                          child: SizedBox(
                            height: 42,
                            child: Row(
                              children: [
                                _modeBtn(cc, t, '浅色', ThemeMode.light),
                                _modeBtn(cc, t, '深色', ThemeMode.dark),
                                _modeBtn(cc, t, '跟随系统', ThemeMode.system),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        // 主题色
                        _Row(
                          title: '主题色',
                          subtitle: '当前：${_accentName(t.accent)}',
                          child: Row(
                            children: [
                              for (final col in AppThemePresets.all)
                                Padding(
                                  padding: const EdgeInsets.only(left: 10),
                                  child: GestureDetector(
                                    onTap: () => t.setAccent(col),
                                    child: Container(
                                      width: 34,
                                      height: 34,
                                      decoration: BoxDecoration(
                                        color: col,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: t.accent == col
                                              ? cc.ink
                                              : Colors.transparent,
                                          width: 2.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        FutureBuilder(
                          future: _preferences,
                          builder: (context, snapshot) => _Row(
                            title: '每次整理张数',
                            subtitle: '点整理页顶部的月份调整',
                            value: snapshot.hasData
                                ? "${snapshot.data!.getInt('round_limit') ?? 16} 张"
                                : '…',
                          ),
                        ),
                        const SizedBox(height: 10),
                        _Row(
                          title: '待删箱保留',
                          subtitle: '到期移出清单，原文件仍保留',
                          value: '7 天',
                        ),
                        const SizedBox(height: 10),
                        FutureBuilder(
                          future: _permission,
                          builder: (context, snapshot) => _Row(
                            title: '相册权限',
                            subtitle: '可在系统设置中调整访问范围',
                            value: snapshot.data?.label ?? '读取中',
                            valueColor: cc.accentDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  String _accentName(Color c) {
    final i = AppThemePresets.all.indexOf(c);
    return i >= 0 ? AppThemePresets.names[i] : '自定义';
  }

  Widget _modeBtn(AppColors c, ThemeController t, String label, ThemeMode m) {
    final on = t.mode == m;
    return Expanded(
      child: GestureDetector(
        onTap: () => t.setMode(m),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: on ? c.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                color: on ? c.accentText : c.ink2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.subtitle,
    this.value,
    this.valueColor,
    this.child,
  });

  final String title;
  final String subtitle;
  final String? value;
  final Color? valueColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GlassCard(
      radius: AppRadius.row,
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 15),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, height: 1.4, color: c.ink3),
                ),
              ],
            ),
          ),
          if (value != null)
            Text(
              value!,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: valueColor ?? c.ink,
              ),
            ),
          ?child,
        ],
      ),
    );
  }
}
