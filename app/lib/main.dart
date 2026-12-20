import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme/theme_controller.dart';
import 'data/repositories/trash_bin.dart';
import 'data/models/media_item.dart';
import 'widgets/glass.dart';
import 'widgets/glass_tab_bar.dart';
import 'widgets/launch_transition.dart';
import 'widgets/tab_switcher.dart';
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
  bool _showSplash = true;

  /// 当前整理范围：null = 所有照片
  String? _albumId;
  String? _albumName;
  MediaFilter _filter = MediaFilter.all;
  final _trash = TrashBin();
  int _trashRevision = 0;

  /// 整理页的 key，切换相簿时强制重建以重新加载队列
  Key _organizeKey = UniqueKey();

  /// 已经访问过的 Tab —— 没访问过的**不构建**。
  ///
  /// 这是切 Tab 卡顿的关键修复：原实现用 IndexedStack 一次性构建全部 4 页，
  /// 于是启动瞬间就要同时加载相册、启动相似扫描、启动足迹扫描，
  /// 主线程被三份重活挤爆。现在按需构建，且只保留访问过的页面。
  final Set<int> _visited = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      // 只自动恢复曾经主动打开且尚未完成的任务。后台绝不主动申请权限。
      final resume = <int>{
        if (prefs.getBool('similar_pending') == true) 1,
        if (prefs.getBool('journey_pending') == true) 2,
      }..removeAll(_visited);
      if (resume.isNotEmpty) setState(() => _visited.addAll(resume));
    });
  }

  void _go(int i) {
    if (i == _index) return;
    setState(() {
      _index = i;
      _visited.add(i);
    });
  }

  List<Widget> _buildPages() {
    return [
      if (_visited.contains(0))
        OrganizePage(
          key: _organizeKey,
          albumId: _albumId,
          albumName: _albumName,
          filter: _filter,
          trash: _trash,
          trashRevision: _trashRevision,
          visible: _index == 0,
        )
      else
        const SizedBox.shrink(),
      if (_visited.contains(1))
        SimilarPage(
          visible: _index == 1,
          trash: _trash,
          onTrashChanged: () {
            if (mounted) setState(() => _trashRevision++);
          },
        )
      else
        const SizedBox.shrink(),
      if (_visited.contains(2))
        FootprintPage(visible: _index == 2)
      else
        const SizedBox.shrink(),
      if (_visited.contains(3))
        AlbumsPage(
          visible: _index == 3,
          onStartOrganize: (albumId, albumName, filter) {
            setState(() {
              _albumId = (albumId.isEmpty) ? null : albumId;
              _albumName = albumName.isEmpty ? null : albumName;
              _filter = filter;
              _organizeKey = UniqueKey();
              _index = 0;
              _visited.add(0);
            });
          },
        )
      else
        const SizedBox.shrink(),
    ];
  }

  void _openSettings() {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, _, _) => SettingsPage(theme: widget.theme),
        transitionsBuilder: (_, anim, _, child) {
          final curved = CurvedAnimation(
            parent: anim,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, 0.04),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = _buildPages();
    return Scaffold(
      body: PaperBackground(
        child: Stack(
          fit: StackFit.expand,
          children: [
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            TabSwitcher(
                              index: _index,
                              children: [
                                for (var i = 0; i < pages.length; i++)
                                  TickerMode(
                                    enabled: i == _index,
                                    child: HeroMode(
                                      enabled: i == _index,
                                      child: pages[i],
                                    ),
                                  ),
                              ],
                            ),
                            Positioned(
                              right: 18,
                              top: 12,
                              child: GlassIconButton(
                                icon: Icons.settings_outlined,
                                tooltip: '设置',
                                onTap: _openSettings,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassTabBar(index: _index, onChanged: _go),
                    ],
                  ),
                ),
              ),
            ),
            if (_showSplash)
              Positioned.fill(
                child: LaunchTransition(
                  onFinished: () => setState(() => _showSplash = false),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
