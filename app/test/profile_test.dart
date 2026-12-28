import 'package:fanpian/data/repositories/review_protection.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/core/theme/theme_controller.dart';
import 'package:fanpian/core/user_preferences.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/media_repository.dart';
import 'package:fanpian/data/repositories/progress_store.dart';
import 'package:fanpian/features/organize/organize_controller.dart';
import 'package:fanpian/features/settings/view/settings_page.dart';
import 'package:fanpian/features/viewer/motion_badge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'index_and_cards_test.dart' show photo;

class _Library extends MediaRepository {
  List<String> deleted = [];
  @override
  Future<Map<String, int>> fileSizes(List<String> ids) async => {
    'a': 101,
    'b': 203,
  };
  @override
  Future<List<String>> deleteByIds(List<String> ids) async {
    submitted.addAll(ids);
    return deleted;
  }

  final submitted = <String>[];
  @override
  Future<void> clearCache() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const progress = ProgressStore();
  setUp(() => SharedPreferences.setMockInitialValues({'deleted_total_v1': 31}));
  test('从旧版累计值迁移，仅记录成功删除项，取消、清空已看记录都不改变统计', () async {
    final sp = await SharedPreferences.getInstance();
    final repo = _Library();
    final c = OrganizeController(repo: repo);
    await c.trash.load();
    await c.trash.add('a', sizeBytes: 999);
    await c.trash.add('b', sizeBytes: 999);
    await c.commitDelete(['a', 'b']);
    expect(progress.cleanup(sp).days, isEmpty);
    repo.deleted = ['a'];
    await c.commitDelete(['a', 'b']);
    await progress.clearSeen();
    final stats = progress.cleanup(sp);
    expect(stats.total, 32);
    expect(stats.measured, 1);
    expect(stats.bytes, 101);
    expect(stats.days.values.single, 1);
    expect(c.trash.ids, ['b']);
    c.dispose();
  });
  test('旧日历按周裁剪，累计数与空间保留', () async {
    final sp = await SharedPreferences.getInstance();
    final day = DateTime(2026, 1, 1);
    await progress.recordCleanup(['x'], {'x': 199}, now: DateTime(2025, 7, 1));
    await progress.recordCleanup(['y'], {}, now: day);
    await progress.recordCleanup(['z'], {'z': 300}, now: day);
    final stats = progress.cleanup(sp);
    expect(stats.days, {CleanupStats.day(day): 2});
    expect(stats.total, 34);
    expect(stats.bytes, 499);
  });
  test('外观与声音偏好重启后保持，普通视频音量独立', () async {
    final sp = await SharedPreferences.getInstance();
    ThemeController(store: sp)
      ..setMode(ThemeMode.dark)
      ..setAccent(AppThemePresets.rose);
    await UserPreferences(sp).set(Preference.motionSound, false);
    await UserPreferences(sp).set(Preference.videoSound, true);
    await sp.reload();
    final theme = ThemeController(store: sp);
    expect(theme.mode, ThemeMode.dark);
    expect(theme.accent, AppThemePresets.rose);
    expect(UserPreferences(sp).get(Preference.motionSound), false);
    expect(UserPreferences(sp).get(Preference.videoSound), true);
  });
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const live = MethodChannel('cn.fanpian/live');
  const probe = MethodChannel('cn.fanpian/motion');
  const disk = MethodChannel('cn.fanpian/round');
  tearDown(() {
    for (final channel in [probe, live, disk]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
  testWidgets('自动播放仅限大图，尊重静音，退出页面停止', (tester) async {
    final prefs = UserPreferences(await SharedPreferences.getInstance());
    await prefs.set(Preference.motionSound, false);
    await prefs.set(Preference.motionAutoplay, true);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(probe, (_) async => true);
    messenger.setMockMethodCallHandler(live, (call) async {
      calls.add(call);
      return call.method == 'play' ? 1 : null;
    });
    Widget view(bool full) => PreferenceScope(
      notifier: prefs,
      child: MaterialApp(
        home: Scaffold(
          body: MotionPhotoView(
            key: ValueKey(full),
            item: photo('2011'),
            fullscreen: full,
            builder: (image, badge) => Stack(children: [image, badge]),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpWidget(view(false));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isEmpty);
    await tester.pumpWidget(view(true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls.single.arguments['sound'], false);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(calls.last.method, 'stop');
  });
  testWidgets('我的显示真实存储与清理数据，可切换实况声音', (tester) async {
    tester.view.physicalSize = const Size(350, 770);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sp = await SharedPreferences.getInstance();
    final prefs = UserPreferences(sp);
    messenger.setMockMethodCallHandler(
      disk,
      (_) async => {'total': 500000000000, 'available': 200000000000},
    );
    await tester.pumpWidget(
      PreferenceScope(
        notifier: prefs,
        child: MaterialApp(
          theme: AppTheme.build(AppColors.light),
          home: SettingsPage(
            theme: ThemeController(store: sp),
            initial: (limit: 16, sort: SortMode.newest, favorite: false),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('31'), findsOneWidget);
    expect(find.text('可用 200.0 GB'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('实况声音'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('实况声音'));
    await tester.pumpAndSettle();
    expect(prefs.get(Preference.motionSound), false);
    expect(tester.takeException(), isNull);
  });

  test('真正删除前跳过新收藏、受保护相簿及非待删项，保护读取失败则停止', () async {
    final repo = _Library()..deleted = ['c'];
    final ctrl = OrganizeController(repo: repo);
    addTearDown(ctrl.dispose);
    await ctrl.trash.load();
    for (final id in ['a', 'b', 'c']) {
      await ctrl.trash.add(id);
    }
    await FavoriteStore.addAll(['a']);
    await ReviewProtection.saveAlbums({'locked'});
    messenger.setMockMethodCallHandler(catalogChannel, (_) async => ['b']);
    addTearDown(() => messenger.setMockMethodCallHandler(catalogChannel, null));
    expect(await ctrl.commitDelete(['a', 'b', 'c', 'x']), 1);
    expect(repo.submitted, ['c']);
    expect(ctrl.trash.ids, ['a', 'b']);
    messenger.setMockMethodCallHandler(catalogChannel, (_) async => null);
    await expectLater(ctrl.commitDelete(['b']), throwsStateError);
    expect(repo.submitted, ['c']);
    expect(ctrl.trash.ids, ['a', 'b']);
  });
}
