import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/user_preferences.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import 'cleanup_card.dart';

typedef RoundOptions = ({int limit, SortMode sort, bool favorite});

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.theme,
    required this.initial,
    required this.onChanged,
  });
  final ThemeController theme;
  final RoundOptions initial;
  final ValueChanged<RoundOptions> onChanged;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  static const _media = MediaPermissionService();
  late Future<MediaAccess> _permission = _media.current();
  late final UserPreferences _prefs;
  late final CleanupStats _stats;
  late var _limit = widget.initial.limit;
  late var _sort = widget.initial.sort;
  late var _favorite = widget.initial.favorite;

  @override
  void initState() {
    super.initState();
    _prefs = context
        .getInheritedWidgetOfExactType<PreferenceScope>()!
        .notifier!;
    _stats = const ProgressStore().cleanup(_prefs.store);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _permission = _media.current());
    }
  }

  void _change(VoidCallback edit) {
    setState(edit);
    widget.onChanged((limit: _limit, sort: _sort, favorite: _favorite));
  }

  Future<void> _order() async {
    final choice = await showAppActionSheet<SortMode>(
      context: context,
      title: '展示顺序',
      subtitle: '决定整理流中照片和视频出现的先后顺序',
      options: [
        for (final mode in SortMode.values)
          AppMenuOption(
            value: mode,
            label: mode.label,
            icon: switch (mode) {
              SortMode.newest => Icons.south_rounded,
              SortMode.oldest => Icons.north_rounded,
              SortMode.largest => Icons.data_usage_rounded,
              SortMode.random => Icons.shuffle_rounded,
            },
            selected: mode == _sort,
          ),
      ],
    );
    if (mounted && choice != null) _change(() => _sort = choice);
  }

  Widget _group(String title, List<Widget> rows) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 24, 0, 9),
          child: Text(
            title,
            style: TextStyle(
              color: c.ink3,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        GlassCard(
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0)
                    Divider(
                      indent: 18,
                      endIndent: 18,
                      height: 1,
                      color: c.glassLine,
                    ),
                  row,
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(
    String title, {
    String? hint,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final c = context.c;
    return ListTile(
      onTap: onTap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 16,
          color: c.ink,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: hint == null
          ? null
          : Text(hint, style: TextStyle(fontSize: 12, color: c.ink3)),
      trailing: trailing,
    );
  }

  Widget _value(String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        text,
        style: TextStyle(
          color: context.c.ink2,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
      const SizedBox(width: 4),
      AppChevron(
        direction: AppChevronDirection.right,
        size: 15,
        color: context.c.ink3,
      ),
    ],
  );

  Widget _toggle(
    String name,
    bool active,
    ValueChanged<bool> onChanged, {
    String? hint,
  }) => _row(
    name,
    hint: hint,
    onTap: () => onChanged(!active),
    trailing: AppSwitch(value: active, onChanged: onChanged),
  );

  Widget _option(Preference key, String label, {String? hint}) => _toggle(
    label,
    key.enabled(context),
    (v) => _prefs.set(key, v),
    hint: hint,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final t = widget.theme;
    final changed =
        widget.initial.limit != _limit || widget.initial.sort != _sort;
    return Scaffold(
      backgroundColor: c.paper,
      body: PaperBackground(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 12, 18, 14),
                    child: Row(
                      children: [
                        Text('我的', style: AppText.h1(c)),
                        const Spacer(),
                        GlassIconButton(
                          icon: Icons.close_rounded,
                          tooltip: '关闭',
                          size: 44,
                          iconSize: 24,
                          onTap: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.pageH,
                        0,
                        AppSpace.pageH,
                        30,
                      ),
                      children: [
                        CleanupCard(stats: _stats),
                        _group('整理偏好', [
                          Column(
                            children: [
                              _row(
                                '每轮数量',
                                trailing: Text(
                                  '$_limit 项',
                                  style: TextStyle(
                                    color: c.accentDeep,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 17,
                                  ),
                                ),
                              ),
                              Slider(
                                min: 10,
                                max: 300,
                                divisions: 290,
                                value: _limit.toDouble(),
                                activeColor: c.accentDeep,
                                inactiveColor: c.paper2,
                                onChanged: (v) =>
                                    _change(() => _limit = v.round()),
                              ),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  18,
                                  0,
                                  18,
                                  16,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    changed
                                        ? '关闭后按新数量和顺序开始下一轮'
                                        : '每轮 10 至 300 项',
                                    style: TextStyle(
                                      color: changed ? c.accentDeep : c.ink3,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          _row(
                            '展示顺序',
                            trailing: _value(_sort.label),
                            onTap: _order,
                          ),
                          _toggle(
                            '右滑收藏',
                            _favorite,
                            (v) => _change(() => _favorite = v),
                            hint: _favorite
                                ? '左滑待删 · 上滑保留'
                                : '左滑待删 · 右滑保留 · 上滑收藏',
                          ),
                          _option(
                            Preference.swipeHints,
                            '滑动提示',
                            hint: '滑动时标出待删、保留或收藏',
                          ),
                          _option(
                            Preference.fullCard,
                            '卡片显示全图',
                            hint: '按原始比例完整显示照片',
                          ),
                          _option(Preference.haptics, '整理时震动'),
                        ]),
                        _group('实况与视频', [
                          _option(
                            Preference.motionSound,
                            '实况声音',
                            hint: '长按照片或轻点「实况」播放原声',
                          ),
                          _option(
                            Preference.motionAutoplay,
                            '自动播放实况',
                            hint: '打开大图时播放一次',
                          ),
                          _option(
                            Preference.videoAutoplay,
                            '自动播放视频',
                            hint: '只在打开视频时播放',
                          ),
                          _option(Preference.videoSound, '视频默认有声'),
                        ]),
                        _group('外观', [
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: c.paper2,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Row(
                                children: [
                                  for (final (mode, name) in const [
                                    (ThemeMode.light, '浅色'),
                                    (ThemeMode.dark, '深色'),
                                    (ThemeMode.system, '跟随系统'),
                                  ])
                                    Expanded(
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: () => t.setMode(mode),
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 180,
                                          ),
                                          curve: Curves.easeOutCubic,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                          decoration: BoxDecoration(
                                            color: t.mode == mode
                                                ? c.accent
                                                : Colors.transparent,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Center(
                                            child: Text(
                                              name,
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: t.mode == mode
                                                    ? FontWeight.w800
                                                    : FontWeight.w600,
                                                color: t.mode == mode
                                                    ? c.accentText
                                                    : c.ink2,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          _row(
                            '主题色',
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final (i, color)
                                    in AppThemePresets.all.indexed)
                                  IconButton(
                                    tooltip: AppThemePresets.names[i],
                                    constraints: const BoxConstraints.tightFor(
                                      width: 40,
                                      height: 44,
                                    ),
                                    padding: EdgeInsets.zero,
                                    onPressed: () => t.setAccent(color),
                                    icon: CircleAvatar(
                                      radius: 15,
                                      backgroundColor: color,
                                      child: t.accent == color
                                          ? Icon(
                                              Icons.check_rounded,
                                              size: 18,
                                              color: c.accentText,
                                            )
                                          : null,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ]),
                        _group('隐私与存储', [
                          FutureBuilder(
                            future: _permission,
                            builder: (context, snap) => _row(
                              '相册权限',
                              trailing: _value(snap.data?.label ?? '系统设置'),
                              onTap: _media.openSettings,
                            ),
                          ),
                          _row('待删箱保留 7 天', hint: '到期仅移出清单，原文件仍保留'),
                          _row('仅在本机处理', hint: '照片、视频和拍摄地点均在本机分析。清理日历仅记录每日数量。'),
                        ]),
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Text(
                            '翻篇  1.0.13',
                            textAlign: TextAlign.center,
                            style: AppText.sub(c),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
