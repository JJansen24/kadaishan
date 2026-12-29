import 'package:fanpian/data/services/review_rules.dart';
import 'package:fanpian/data/services/cleanup_plan.dart';

import 'dart:async';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/data/services/blur_scan.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/progress_store.dart';
import 'package:fanpian/data/repositories/review_catalog.dart';
import 'package:fanpian/data/repositories/review_protection.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/organize/organize_controller.dart';
import 'package:fanpian/features/organize/view/efficient_page.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';
import 'package:fanpian/widgets/media_thumb.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'similarity_test.dart' show makePhoto;

Map<String, Object?> row(int id, {bool video = false, int size = 4096}) => {
  'id': '$id',
  'album': 'a',
  'folder': 'WeChat',
  'width': 1024,
  'height': 1024,
  'created': DateTime(2024, 1, id).millisecondsSinceEpoch,
  'added': 1,
  'duration': 0,
  'modified': 10,
  'orientation': 0,
  'video': video,
  'bytes': size,
  'kind': video ? 'recording' : 'screenshot',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final bytes = makePhoto();
    for (var i = 1; i < 8; i++) {
      thumbCache.put('$i', 2048, bytes);
    }
    messenger.setMockMethodCallHandler(catalogChannel, (call) async {
      if (call.method == 'protected') return ['1', '2', '3'];
      if (call.method == 'digest') {
        return call.arguments['id'] == '3' ? 'different' : 'same';
      }
      if (call.method != 'page') throw StateError('Unexpected ${call.method}');
      return call.arguments['before'] == null ? [row(3), row(2), row(1)] : [];
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(catalogChannel, null);
    messenger.setMockMethodCallHandler(blurChannel, null);
    thumbCache.clear();
  });
  test('专项分类重叠不重复计数，保护相簿、收藏、已看和待删均跳过', () {
    final data = ReviewCatalog(
      [
        for (var i = 1; i <= 6; i++)
          CatalogEntry(
            MediaItem.fromStore(
              row(i, video: true, size: i == 6 ? 200 << 20 : 201 << 20),
            ),
            album: i == 1 ? 'locked' : 'a',
            kind: 'recording',
          ),
      ],
      favorites: {'2'},
      protectedAlbums: {'locked'},
      reviewed: (id) => id == '3',
      pending: (id) => id == '4',
      now: DateTime(2026),
    );
    expect(data.all.total, 6);
    expect(data.all.reviewed, 4);
    expect(data.videos.entries.single.id, '5');
    expect(data.recordings.entries.length, 2);
    expect(data.all.bytes, 401 << 20);
    expect(data.candidates.values.single.map((e) => e.id), [
      '1',
      '2',
      '3',
      '5',
    ]);
  });
  test('文件等长不等于内容重复，有收藏优先用作保留项', () async {
    final all = await CatalogEntry.pages().expand((v) => v).toList();
    final data = ReviewCatalog(
      all,
      favorites: {'2'},
      protectedAlbums: {},
      reviewed: (_) => false,
      pending: (_) => false,
      now: DateTime(2026),
    );
    final scan = CatalogScan();
    await scan.copies(data, (_, _) {});
    expect(scan.result.entries.map((e) => e.id), ['2', '1']);
    expect(scan.result.keep, {'2'});
  });
  test('保护范围跨页面可读，取消保护不会取消原有收藏', () async {
    await FavoriteStore.addAll(['5']);
    await ReviewProtection.saveAlbums({'a'});
    expect(await ReviewProtection.load(), {'1', '2', '3', '5'});
    await ReviewProtection.saveAlbums({});
    expect(await ReviewProtection.load(), {'5'});
  });
  test('模糊检查先取缓存，只计算新增或修改项，无法判断的照片不推荐', () async {
    final cache = <String, (String, double)>{};
    final calls = <String>[];
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      final rows = (call.arguments['rows'] as Map).cast<String, String>();
      if (call.method == 'cached') {
        return {
          for (final id in rows.keys)
            if (cache[id]?.$1 == rows[id]) id: cache[id]!.$2,
        };
      }
      calls.addAll(rows.keys);
      for (final id in rows.keys) {
        cache[id] = (
          rows[id]!,
          id == '2'
              ? -1.0
              : id == '3'
              ? 36.0
              : 18.0,
        );
      }
      return {for (final id in rows.keys) id: cache[id]!.$2};
    });
    final items = [for (int i = 1; i <= 3; i++) MediaItem.fromStore(row(i))];
    final first = BlurScan();
    final found = <MediaItem>[];
    await first.scan(items, onBatch: found.addAll);
    expect(first.skipped, 1);
    expect(found.single.id, '1');
    calls.clear();
    final warm = BlurScan();
    await warm.scan(items, onBatch: (_) {});
    expect(warm.reused, 3);
    expect(calls, isEmpty);
    items[1] = MediaItem.fromStore({...row(2), 'modified': 22});
    await BlurScan().scan(items, onBatch: (_) {});
    expect(calls, ['2']);
  });

  Future<OrganizeController> launch(
    WidgetTester t, {
    AppColors theme = AppColors.dark,
  }) async {
    await t.binding.setSurfaceSize(const Size(360, 760));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final ctrl = OrganizeController();
    addTearDown(ctrl.dispose);
    await ctrl.trash.load();
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(theme),
        builder: (_, child) =>
            PreviewLibrary(trash: ctrl.trash, changed: () {}, child: child!),
        home: EfficientPage(controller: ctrl),
      ),
    );
    await t.pumpAndSettle();
    return ctrl;
  }

  Future<void> tap(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }

  testWidgets('浅色分组可按月打开，按原始名称或中文名称查找相簿', (t) async {
    await launch(t, theme: AppColors.light);
    await t.scrollUntilVisible(
      find.text('按月'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(t, '按月');
    await t.ensureVisible(find.text('1 月'));
    await tap(t, '1 月');
    expect(find.text('2024 年 1 月'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await t.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await t.pumpAndSettle();
    expect(find.textContaining('继续上次 · 2024 年 1 月'), findsOneWidget);
    await t.scrollUntilVisible(
      find.byType(TextField),
      170,
      scrollable: find.byType(Scrollable).first,
    );
    for (final name in ['wechat', '微信', '不存在']) {
      await t.enterText(find.byType(TextField), name);
      await t.pumpAndSettle();
      expect(
        find.textContaining('没找到这个相簿'),
        name == '不存在' ? findsOneWidget : findsNothing,
      );
    }
    await t.tap(find.byTooltip('清空搜索'));
    await t.pumpAndSettle();
    expect(find.text('微信'), findsOneWidget);
  });

  testWidgets('整库检查未完成即可进入部分结果，晚到的结果不再改动页面', (t) async {
    messenger.setMockMethodCallHandler(
      catalogChannel,
      (call) async => call.arguments['before'] == null
          ? [
              for (int i = 1; i <= 6; i++) {...row(i), 'kind': null},
            ]
          : [],
    );
    final last = Completer<Map<String, double>>();
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      if (call.method == 'cached') return {'1': 20.0};
      return last.future;
    });
    await launch(t);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -280));
    await t.pumpAndSettle();
    await t.tap(find.text('可能模糊的照片'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 450));
    await tap(t, '先看已找到的 1 张');
    last.complete({'2': 20.0});
    await t.pumpAndSettle();
    expect(find.textContaining('部分结果'), findsOneWidget);
    expect(find.byType(MediaThumb), findsOneWidget);
  });

  testWidgets('智能建议按需启动，查看理由后可暂停此类建议', (t) async {
    var started = false;
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      if (call.method == 'insights') return <String, String>{};
      if (call.method == 'inspect') {
        started = true;
        return {'1': 'receipt', '2': 'qr', '3': 'chat'};
      }
      return null;
    });
    await launch(t);
    await tap(t, '智能建议');
    expect(started, isFalse);
    final info = find.byTooltip('旧截图的推荐原因');
    await t.ensureVisible(info);
    await t.tap(info);
    await t.pumpAndSettle();
    await tap(t, '少推荐这类');
    expect(find.text('开始挑选'), findsNothing);
    await tap(t, '开始本机检查');
    expect(started, isTrue);
    expect(find.text('本机检查完成'), findsOneWidget);
    expect(find.text('先看看这 2 项'), findsOneWidget);
    expect(find.text('疑似付款凭证'), findsOneWidget);
  });
  testWidgets('今日一小批处理完就结束，不追加同类项目', (t) async {
    messenger.setMockMethodCallHandler(catalogChannel, (call) async {
      if (call.method == 'protected') return <String>[];
      if (call.arguments['before'] != null) return [];
      return [for (var i = 1; i <= 6; i++) row(i)];
    });
    messenger.setMockMethodCallHandler(
      blurChannel,
      (_) async => <String, String>{},
    );
    final ctrl = await launch(t);
    await tap(t, '智能建议');
    expect(find.text('先看看这 4 项'), findsOneWidget);
    await tap(t, '开始挑选');
    expect(find.textContaining('已选'), findsNothing);
    await tap(t, '全选');
    await tap(t, '保留所选');
    await tap(t, '保留所选');
    expect(find.text('今天已整理 4 项'), findsOneWidget);
    expect(find.text('今天先到这里'), findsOneWidget);
    expect(find.text('旧截图'), findsOneWidget);
    expect(ctrl.trash.count, 0);
  });
  testWidgets('专项网格支持全选和反选，取消确认不影响清单，保留跨轮次生效', (t) async {
    final ctrl = await launch(t);
    await tap(t, '批量整理');
    await tap(t, '全选');
    expect(find.textContaining('已选 3 项'), findsOneWidget);
    await tap(t, '移入待删箱');
    await tap(t, '取消');
    expect(ctrl.trash.count, 0);
    await tap(t, '反选');
    expect(find.textContaining('已选 3 项'), findsNothing);
    final first = t.getCenter(find.byType(MediaThumb).first);
    final gesture = await t.startGesture(first);
    await t.pump(const Duration(milliseconds: 650));
    await gesture.moveTo(first + const Offset(119, 0));
    await gesture.up();
    await t.pumpAndSettle();
    expect(find.textContaining('已选 2 项'), findsOneWidget);
    await tap(t, '保留所选');
    await tap(t, '保留所选');
    expect((await const ProgressStore().loadSeen()).length, 2);
    expect(find.textContaining('还有 1 项待整理'), findsOneWidget);
  });
  testWidgets('重复项全选只会标记副本，原件及同大小的其他内容保留', (t) async {
    final ctrl = await launch(t);
    await tap(t, '重复文件');
    await tap(t, '全选');
    expect(find.textContaining('已选 1 项'), findsOneWidget);
    await tap(t, '移入待删箱');
    await tap(t, '移入待删箱');
    expect(ctrl.trash.ids, ['2']);
    expect(find.textContaining('还有 2 项待整理'), findsOneWidget);
  });
  testWidgets('短时整理退出后不重复推荐已跳过项目', (t) async {
    final ctrl = await launch(t);
    await tap(t, '整理 3 分钟');
    await t.tap(find.byTooltip('跳过'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('返回整理'));
    await t.pumpAndSettle();
    expect(ctrl.reviewedSuggestions, {'3'});
    expect(
      (await SharedPreferences.getInstance()).getStringList(
        'reviewed_suggestions',
      ),
      ['3'],
    );
    expect(find.textContaining('还有 2 项待整理'), findsOneWidget);
  });

  test('近 30 天按入库时间筛选，排除保护、已看、待删、过期和未来项', () {
    final now = DateTime(2026, 6, 15);
    final data = ReviewCatalog(
      [
        for (var i = 1; i <= 7; i++)
          CatalogEntry(
            MediaItem.fromStore(row(i)),
            album: i == 1 ? 'locked' : 'a',
            kind: 'screenshot',
            added:
                now
                    .subtract(
                      Duration(
                        days: switch (i) {
                          5 => 31,
                          6 => 30,
                          7 => -1,
                          _ => 1,
                        },
                      ),
                    )
                    .millisecondsSinceEpoch ~/
                1000,
          ),
      ],
      favorites: {'2'},
      protectedAlbums: {'locked'},
      reviewed: (id) => id == '3',
      pending: (id) => id == '4',
      now: now,
    );
    final plan = CleanupPlan(CleanupGoal.recent, data, now: now);
    expect(plan.entries.single.id, '6');
    expect(plan.bytes, 4096);
  });
  testWidgets('空间目标不预选，核对副本后保留一份并记录整批和原因', (t) async {
    final ctrl = await launch(t);
    await tap(t, '释放 1 GB');
    await tap(t, '先核对重复文件');
    expect(find.byType(MediaThumb), findsNWidgets(2));
    expect(ctrl.trash.count, 0);
    await tap(t, '全选');
    expect(find.textContaining('本次预计可释放 8'), findsOneWidget);
    await tap(t, '移入待删箱');
    await tap(t, '移入待删箱');
    expect(find.text('查看待删箱'), findsOneWidget);
    expect(ctrl.trash.ids, unorderedEquals(['2', '3']));
    expect(ctrl.trash.items.map((e) => e.batchKey).toSet(), hasLength(1));
    expect(
      ctrl.trash.items.map((e) => e.reasonLabel),
      unorderedEquals(['重复副本', '截图']),
    );
  });

  testWidgets('按目标勾选到达 1 GB 后停止，未确认不进待删箱', (t) async {
    messenger.setMockMethodCallHandler(catalogChannel, (call) async {
      return call.arguments['before'] == null
          ? [
              row(3, size: 600 << 20),
              row(2, size: 424 << 20),
              row(1, size: 300 << 20),
            ]
          : [];
    });
    final ctrl = await launch(t);
    await tap(t, '释放 1 GB');
    await tap(t, '选到 1 GB');
    expect(find.textContaining('已达到预选目标'), findsOneWidget);
    await tap(t, '移入待删箱');
    expect(find.text('将 2 项移入待删箱？'), findsOneWidget);
    await tap(t, '取消');
    expect(ctrl.trash.count, 0);
  });

  testWidgets('新增只看入库时间，退出和只处理一部分都保留进度，全部完成才推进', (t) async {
    final prefs = await SharedPreferences.getInstance();
    final start = Arrivals.since(
      prefs,
      DateTime.now().subtract(const Duration(days: 12)),
    );
    messenger.setMockMethodCallHandler(catalogChannel, (call) async {
      if (call.arguments['before'] != null) return [];
      return [
        {...row(3, video: true), 'added': start + 100},
        {...row(2), 'added': start + 120},
        {...row(1), 'added': start - 1},
      ];
    });
    final ctrl = await launch(t);
    expect(find.text('新增 2 项待整理'), findsOneWidget);
    expect(find.textContaining('含 1 张截图'), findsOneWidget);
    await tap(t, '现在整理');
    await t.pageBack();
    await t.pumpAndSettle();
    expect(Arrivals.since(prefs, DateTime.now()), start);
    await tap(t, '现在整理');
    await t.tap(find.bySemanticsLabel('选择第 1 项').first);
    await t.pumpAndSettle();
    await tap(t, '保留所选');
    await tap(t, '保留所选');
    expect(find.text('新增 1 项待整理'), findsOneWidget);
    expect(Arrivals.since(prefs, DateTime.now()), start);
    await tap(t, '现在整理');
    await tap(t, '全选');
    await tap(t, '移入待删箱');
    await tap(t, '移入待删箱');
    expect(find.text('现在整理'), findsNothing);
    expect(Arrivals.since(prefs, DateTime.now()), greaterThan(start));
    expect(ctrl.trash.count, 1);
    expect(find.textContaining('还有 1 项待整理'), findsOneWidget);
  });
  testWidgets('小屏新建规则，保存后直接打开、编辑及移除不影响原件', (t) async {
    final ctrl = await launch(t);
    await tap(t, '新建规则');
    await t.enterText(find.byType(TextField).first, '老截图');
    await tap(t, '截图');
    await tap(t, '90 天前');
    expect(find.textContaining('符合条件 3 项'), findsOneWidget);
    await tap(t, '保存规则');
    await tap(t, '老截图');
    expect(find.byType(MediaThumb), findsNWidgets(3));
    await t.pageBack();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('编辑规则'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('删除规则'));
    await t.pumpAndSettle();
    await tap(t, '删除规则');
    expect(find.text('老截图'), findsNothing);
    expect(ctrl.trash.count, 0);
    expect(ctrl.seenIds, isEmpty);
  });

  testWidgets('从模板开始，搜索并选择相簿，仅查看不保存', (t) async {
    await launch(t);
    await tap(t, '新建规则');
    await tap(t, '大视频');
    expect(find.textContaining('暂时没有匹配项'), findsOneWidget);
    await tap(t, '半年前截图和录屏');
    await tap(t, '全部相簿');
    await t.enterText(find.byType(TextField).last, 'wechat');
    await t.pumpAndSettle();
    await tap(t, '微信');
    await tap(t, '仅本次查看');
    expect(find.byType(MediaThumb), findsNWidgets(3));
    expect(ReviewRule.load(await SharedPreferences.getInstance()), isEmpty);
  });
}
