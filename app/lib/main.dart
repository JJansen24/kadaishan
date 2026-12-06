import 'package:flutter/material.dart';

import 'core/theme/theme_controller.dart';
import 'core/theme/app_colors.dart';
import 'widgets/glass.dart';
import 'widgets/glass_tab_bar.dart';
import 'features/organize/view/organize_page.dart';
import 'features/similar/view/similar_page.dart';
import 'features/footprint/view/footprint_page.dart';
import 'features/albums/view/albums_page.dart';
import 'features/settings/view/settings_page.dart';

void main() {
  runApp(const FanPianApp());
}

class FanPianApp extends StatefulWidget {
  const FanPianApp({super.key});

  @override
  State<FanPianApp> createState() => _FanPianAppState();
}

class _FanPianAppState extends State<FanPianApp> {
  final _theme = ThemeController();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _theme,
      builder: (context, _) {
        return MaterialApp(
          title: '翻篇',
          debugShowCheckedModeBanner: false,
          themeMode: _theme.mode,
          theme: _theme.themeFor(Brightness.light),
          darkTheme: _theme.themeFor(Brightness.dark),
          // 跟随系统时由 MediaQuery 提供平台亮度，MaterialApp 会自动切换
          home: RootShell(theme: _theme),
        );
      },
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key, required this.theme});
  final ThemeController theme;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;

  late final List<Widget> _tabs = <Widget>[
    OrganizePage(),
    const SimilarPage(),
    const FootprintPage(),
    AlbumsPage(
      onStartOrganize: (albumId, albumName) {
        // 从相簿进入整理：切到整理页
        setState(() => _index = 0);
      },
    ),
  ];

  void _openSettings() {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, __, ___) => SettingsPage(theme: widget.theme),
        transitionsBuilder: (_, anim, __, child) {
          final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PaperBackground(
        child: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.tabbarReserve),
                child: IndexedStack(index: _index, children: _tabs),
              ),
            ),
            GlassTabBar(index: _index, onChanged: (i) => setState(() => _index = i)),
            // 右上角设置入口（统一悬浮）
            Positioned(
              right: 16,
              top: MediaQuery.paddingOf(context).top + 6,
              child: GlassIconButton(icon: Icons.settings_outlined, onTap: _openSettings),
            ),
          ],
        ),
      ),
    );
  }
}