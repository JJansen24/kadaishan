import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/footprint_repository.dart';
import 'package:fanpian/data/services/blur_scan.dart';
import 'package:fanpian/data/services/photo_detail.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/footprint/widgets/trip_stories.dart';
import 'package:fanpian/features/footprint/widgets/journey_map.dart';
import 'package:fanpian/features/organize/organize_controller.dart';
import 'package:fanpian/features/organize/widgets/cleanup_suggestions.dart';
import 'package:fanpian/features/similar/view/photo_compare.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';
import 'package:fanpian/widgets/media_thumb.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'similarity_test.dart';

MediaItem photo(int d) => MediaItem.fromAsset(
  AssetEntity(
    id: '$d',
    typeInt: 1,
    width: 900,
    height: 1200,
    createDateSecond: DateTime(2025, 12, d).millisecondsSinceEpoch ~/ 1000,
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final sample = makePhoto();
    for (final i in [1, 2, 3]) {
      thumbCache.put('$i', 2048, sample);
    }
  });
  tearDown(thumbCache.clear);
  test('跨年连续日期合并，中间空一整天拆分，不改原列表', () {
    final items = [photo(34), photo(32), photo(31), photo(32)];
    final trips = splitTrips(items);
    expect(trips.map((e) => e.length), [1, 2]);
    expect(trips.last.last.length, 2);
    expect(items.first.id, '34');
    expect(splitTrips([]), isEmpty);
  });
  test('无细节的纯色图片不会被建议为模糊照片', () {
    expect(
      detailScore(makeImage(w: 96, h: 96, r: 125, g: 125, b: 125)),
      isNull,
    );
    expect(detailScore(makePhoto()), greaterThan(0));
  });
  testWidgets('帮我挑复用缓存，显示推荐原因后等待手动决定', (t) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      if (call.method == 'insights') {
        return {'1': 'photo|10|ok|other', '2': 'photo|40|ok|other'};
      }
      if (call.method == 'inspect') {
        final rows = call.arguments['rows'] as Map;
        expect(rows.keys, ['3']);
        expect(rows['3'], startsWith('q|'));
        return {'3': 'photo|350|ok|other'};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(blurChannel, null));
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: PhotoCompare(items: [photo(1), photo(2), photo(3)]),
      ),
    );
    await t.tap(find.text('帮我挑'));
    await t.pumpAndSettle();
    expect(find.textContaining('第 3 张 · 画质参考'), findsOneWidget);
    expect(find.textContaining('细节更清晰'), findsWidgets);
    expect(find.text('就留这张'), findsNWidgets(2));
  });
  testWidgets('对比共用缩放，替换第二张后只返回指定保留项', (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.push<String>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      PhotoCompare(items: [photo(1), photo(2), photo(3)]),
                ),
              );
            },
            child: const Text('对比'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('对比'));
    await tester.pumpAndSettle();
    final views = tester
        .widgetList<InteractiveViewer>(find.byType(InteractiveViewer))
        .toList();
    expect(
      views.first.transformationController,
      same(views.last.transformationController),
    );
    await tester.tap(find.byType(MediaThumb).last);
    await tester.pump();
    await tester.tap(find.text('就留这张').last);
    await tester.pumpAndSettle();
    expect(result, '3');
  });
  testWidgets('旅程相册按天展开，地图使用实际拍摄点', (tester) async {
    final items = [photo(1), photo(2)];
    final region = FootprintRegion(
      name: '广东',
      items: items,
      captions: const {'1': '深圳', '2': '深圳'},
      coordinates: const {'1': (22.5, 114.1), '2': (22.6, 114.0)},
      photos: 2,
      videos: 0,
      coverItems: items,
      firstVisit: items.first.createdAt,
      lastVisit: items.last.createdAt,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: TripStories(region: region, items: items, name: '广东'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('深圳'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TripRouteMap>(find.byType(TripRouteMap)).stops.length,
      2,
    );
    expect(find.textContaining('第 1 天'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
  testWidgets('建议整理只读取所选类别，保留首页进度与待删清单', (tester) async {
    final ctrl = OrganizeController(albumId: 'a');
    addTearDown(ctrl.dispose);
    await ctrl.trash.load();
    ctrl.reviewedSuggestions.add('7');
    final scope = suggestionScope(ctrl, DateTime(2026));
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(typesChannel, null));
    Map? query;
    messenger.setMockMethodCallHandler(typesChannel, (call) async {
      query = call.arguments;
      return [
        {
          'id': '1',
          'width': 900,
          'height': 1200,
          'duration': 0,
          'created': 1,
          'modified': 0,
          'bytes': 200,
          'orientation': 0,
          'video': false,
        },
      ];
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            PreviewLibrary(trash: ctrl.trash, changed: () {}, child: child!),
        theme: AppTheme.build(AppColors.dark),
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () =>
                openSuggestions(ctx, ctrl, {'oldScreens': 1}, scope, 30, () {}),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(query, isNull);
    await tester.tap(find.text('旧截图'));
    await tester.pumpAndSettle();
    expect(query?['filter'], 'screenshot');
    expect(query?['until'], scope['screenshotBefore']);
    expect(query?['album'], 'a');
    expect(query?['excluded'], contains('7'));
    expect(find.byTooltip('返回整理'), findsOneWidget);
    await tester.tap(find.byTooltip('跳过'));
    await tester.pumpAndSettle();
    expect(ctrl.reviewedSuggestions, contains('1'));
    expect(ctrl.total, 0);
    expect(ctrl.trash.count, 0);
  });
}
