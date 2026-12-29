import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/app_haptics.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_controller.dart';
import '../../../core/user_preferences.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../data/services/thumb_cache.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import '../../footprint/widgets/journey_map.dart';
import 'cleanup_card.dart';
import 'cloud_backup_page.dart';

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
  static const _storageChannel = MethodChannel('cn.fanpian/round');
  late Future<MediaAccess> _permission = _media.current();
  late final UserPreferences _prefs;
  late final CleanupStats _stats;
  late var _limit = widget.initial.limit;
  late var _sort = widget.initial.sort;
  late var _favorite = widget.initial.favorite;
  int? _cacheBytes;
  int? _mapCacheBytes;
  int? _indexBytes;
  String? _versionName;
  bool _showManageMedia = false;
  bool _manageMediaGranted = false;
  bool _clearingCache = false;

  @override
  void initState() {
    super.initState();
    _prefs = context
        .getInheritedWidgetOfExactType<PreferenceScope>()!
        .notifier!;
    _stats = const ProgressStore().cleanup(_prefs.store);
    WidgetsBinding.instance.addObserver(this);
    _loadAppStorage();
    _loadManageMedia();
  }

  Future<void> _loadManageMedia() async {
    try {
      final supported = await _media.supportsManageMedia();
      if (!mounted) return;
      if (!supported) {
        if (_showManageMedia) setState(() => _showManageMedia = false);
        return;
      }
      final granted = await _media.canManageMedia();
      if (!mounted) return;
      setState(() {
        _showManageMedia = true;
        _manageMediaGranted = granted;
      });
    } catch (_) {
      // 测试环境或部分定制系统忽略
    }
  }

  Future<void> _openManageMedia() async {
    try {
      await _media.requestManageMedia();
    } catch (_) {
      if (mounted) {
        showAppToast(context, '当前系统未提供媒体管理设置入口', tone: AppToastTone.warning);
      }
    }
  }

  Future<void> _loadAppStorage() async {
    try {
      final raw = await _storageChannel.invokeMapMethod<String, dynamic>(
        'appStorage',
      );
      if (!mounted || raw == null) return;
      setState(() {
        _cacheBytes = (raw['cacheBytes'] as num?)?.toInt();
        _mapCacheBytes = (raw['mapCacheBytes'] as num?)?.toInt();
        _indexBytes = (raw['indexBytes'] as num?)?.toInt();
        final v = raw['versionName'] as String?;
        if (v != null && v.isNotEmpty) _versionName = v;
      });
    } on MissingPluginException {
      // 测试环境无原生实现时静默忽略
    } on PlatformException {
      // 忽略读取异常
    }
  }

  Future<void> _clearCache() async {
    if (_clearingCache) return;
    final before = _cacheBytes ?? 0;
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: '清理应用缓存？',
      message:
          '将清除地图瓦片、临时缩略图和可重建的整理索引（约 ${formatBytes(before)}）。\n不会删除你的照片原件、收藏、足迹索引或清理日历。',
      icon: Icons.cleaning_services_outlined,
      cancelLabel: '取消',
      confirmLabel: '清理缓存',
    );
    if (!mounted || confirmed != true) return;
    setState(() => _clearingCache = true);
    try {
      thumbCache.clear();
      await clearFootprintMapCache();
      final afterRaw = await _storageChannel.invokeMapMethod<String, dynamic>(
        'clearAppCache',
      );
      if (!mounted) return;
      final after = (afterRaw?['cacheBytes'] as num?)?.toInt() ?? 0;
      setState(() {
        _cacheBytes = after;
        _mapCacheBytes = (afterRaw?['mapCacheBytes'] as num?)?.toInt() ?? 0;
        _indexBytes = (afterRaw?['indexBytes'] as num?)?.toInt() ?? _indexBytes;
      });
      final freed = (before - after).clamp(0, before);
      showAppToast(
        context,
        freed > 1024 ? '已清理缓存，释放 ${formatBytes(freed)}' : '缓存已清理干净',
        tone: AppToastTone.success,
      );
    } catch (_) {
      if (mounted) {
        showAppToast(context, '清理缓存失败，请稍后重试', tone: AppToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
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
      _loadManageMedia();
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
    onTap: () {
      AppHaptics.select(context);
      onChanged(!active);
    },
    trailing: AppSwitch(value: active, onChanged: onChanged),
  );

  Widget _option(Preference key, String label, {String? hint}) =>
      _toggle(label, key.enabled(context), (v) {
        _prefs.set(key, v);
        if (v && key == Preference.haptics) AppHaptics.select(context);
      }, hint: hint);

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
                          _option(
                            Preference.haptics,
                            '触感反馈',
                            hint: '切换、选择和整理时轻振',
                          ),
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
                          if (_showManageMedia)
                            _row(
                              '应用内快捷删除',
                              hint: '开启后在待删箱彻底删除可免去系统反复确认',
                              trailing: _value(
                                _manageMediaGranted ? '已开启' : '去开启',
                              ),
                              onTap: _openManageMedia,
                            ),
                          _row(
                            '清理缓存',
                            hint: _cacheBytes == null
                                ? '地图、缩略图及整理索引缓存（不影响照片原件）'
                                : '地图 ${formatBytes(_mapCacheBytes ?? 0)} · 本机索引 ${formatBytes(_indexBytes ?? 0)}',
                            trailing: _value(
                              _clearingCache
                                  ? '清理中…'
                                  : _cacheBytes == null
                                  ? '计算中'
                                  : _cacheBytes! < 1024
                                  ? '0 B'
                                  : formatBytes(_cacheBytes!),
                            ),
                            onTap: _clearingCache ? null : _clearCache,
                          ),
                          if (const bool.fromEnvironment(
                            'FANPIAN_ENABLE_CLOUD',
                          ))
                            _row(
                              '加密云备份',
                              hint: '默认关闭 · 按相簿手动加密备份与恢复原件',
                              trailing: _value('进入'),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => const CloudBackupPage(),
                                ),
                              ),
                            ),
                          _row('待删箱保留 7 天', hint: '到期仅移出清单，原文件仍保留'),
                          _row('仅在本机处理', hint: '整理、相似与足迹均在本机分析。清理日历仅记录每日数量。'),
                        ]),
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: Text(
                            _versionName == null ? '翻篇' : '翻篇  $_versionName',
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
