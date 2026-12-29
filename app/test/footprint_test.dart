import 'package:flutter/services.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/footprint_repository.dart';
import 'package:fanpian/data/repositories/trash_bin.dart';
import 'package:fanpian/data/repositories/progress_store.dart';
import 'package:fanpian/data/services/region_lookup.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/footprint/view/footprint_page.dart';
import 'package:fanpian/features/footprint/widgets/journey_map.dart';
import 'package:fanpian/features/footprint/widgets/journey_timeline.dart';
import 'package:fanpian/widgets/media_thumb.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';
import 'package:fanpian/features/viewer/video_viewer_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import 'similarity_test.dart' show makePhoto;

MediaItem _item(
  String id,
  int day, {
  bool video = false,
  int width = 1080,
  int height = 720,
}) => MediaItem.fromAsset(
  AssetEntity(
    id: id,
    typeInt: video ? 2 : 1,
    width: width,
    height: height,
    createDateSecond: DateTime(2026, 3, day).millisecondsSinceEpoch ~/ 1000,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('附近回忆使用文件坐标，排除当前文件和 500 米外的项目', () {
    final moment = DateTime(2026, 3);
    final region = FootprintRegion(
      name: '北京',
      items: [for (var i = 0; i < 4; i++) _item('$i', i + 1, video: i == 1)],
      captions: const {},
      coordinates: const {
        '0': (39.9, 116.4),
        '1': (39.904, 116.4),
        '2': (39.905, 116.4),
      },
      photos: 3,
      videos: 1,
      coverItems: const [],
      firstVisit: moment,
      lastVisit: moment,
    );
    final result = FootprintRepository().nearby([region], (39.9, 116.4), '0');
    expect(result!.items.single.id, '1');
    expect(result.videos, 1);
    expect(FootprintRepository().nearby([region], (30, 120), '0'), isNull);
  });

  testWidgets('拍摄地点从缩略图展开为地图，可以返回信息面板', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final item = _item('91', 1);
    thumbCache.put(item.id, 512, makePhoto());
    addTearDown(thumbCache.clear);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => openPhotoLocation(
                ctx,
                item,
                (39.9, 116.4),
                '北京',
                '2026年3月1日',
                const Rect.fromLTWH(40, 400, 52, 52),
              ),
              child: const Text('地点'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('地点'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('查看附近照片'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭拍摄地图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('地点'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('足迹写入每批结果，重开跳过无位置项，读取异常留待重试', () async {
    const channel = MethodChannel('test/journey');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final saved = <String, List<String>>{};
    final reads = <String>[];
    var version = 'one';
    var available = 26;
    var interrupt = true;
    Map<String, Object?> row(String id) => {
      'id': id,
      'video': false,
      'created': 1700000000000,
      'modified': 1,
      'width': 1280,
      'height': 720,
      'duration': 0,
      'orientation': 0,
      'bytes': 4000,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'page') {
        if (args['before'] != null) return {'before': null};
        final items = <Map<String, Object?>>[];
        var hits = 0;
        for (var i = 0; i < available; i++) {
          final id = '$i';
          final v = i == 0 ? version : 'one';
          final cached = saved[id];
          if (cached == null || cached[1] != v) {
            items.add({...row(id), 'version': v});
          } else {
            hits++;
            if (cached[2].isNotEmpty) {
              items.add({...row(id), 'area': cached[2], 'caption': cached[3]});
            }
          }
        }
        return {'before': '0', 'items': items, 'reused': hits};
      }
      if (call.method == 'locations') {
        final ids = (args['ids'] as Map).keys.cast<String>();
        if (interrupt && ids.contains('24')) {
          throw PlatformException(code: 'interrupted');
        }
        reads.addAll(ids);
        return {
          for (final id in ids)
            if (id != '25') id: id == '0' ? [23.13, 113.26] : <double>[],
        };
      }
      if (call.method == 'save') {
        for (final r in args['rows'] as List) {
          final entry = List<String>.from(r as List);
          saved[entry[0]] = entry;
        }
        return null;
      }
      throw UnsupportedError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final partial = <FootprintRegion>[];
    await expectLater(
      FootprintRepository(channel: channel).scan(onSnapshot: partial.addAll),
      throwsA(isA<PlatformException>()),
    );
    expect(saved.length, 24);
    expect(partial.single.name, '广东');
    expect(saved['1']![2], isEmpty);
    interrupt = false;
    reads.clear();
    final warm = FootprintRepository(channel: channel);
    expect((await warm.scan()).single.total, 1);
    expect(warm.reused, 24);
    expect(reads, ['24', '25']);
    expect(warm.unreadable, 1);
    expect(saved.containsKey('25'), isFalse);
    version = 'two';
    reads.clear();
    await warm.scan();
    expect(reads, ['0', '25']);
    available = 0;
    expect(await warm.scan(), isEmpty);
  });

  test('34 个省级地区离线查找，境外坐标不强行归类', () async {
    const cities = <String, GeoPoint>{
      '广东': (23.13, 113.26),
      '北京': (39.90, 116.40),
      '广西': (22.82, 108.37),
      '江苏': (32.06, 118.8),
      '西藏': (29.65, 91.12),
      '新疆': (43.82, 87.62),
      '内蒙古': (40.82, 111.66),
      '重庆': (29.56, 106.55),
      '四川': (30.57, 104.07),
      '云南': (25.04, 102.71),
      '贵州': (26.65, 106.63),
      '上海': (31.23, 121.47),
      '天津': (39.12, 117.2),
      '黑龙江': (45.8, 126.53),
      '吉林': (43.88, 125.32),
      '辽宁': (41.8, 123.43),
      '山东': (36.65, 117.0),
      '山西': (37.87, 112.55),
      '陕西': (34.34, 108.94),
      '河北': (38.04, 114.51),
      '河南': (34.75, 113.62),
      '湖南': (28.23, 112.94),
      '湖北': (30.59, 114.31),
      '安徽': (31.82, 117.23),
      '浙江': (30.27, 120.15),
      '江西': (28.68, 115.86),
      '福建': (26.08, 119.30),
      '海南': (20.02, 110.32),
      '甘肃': (36.06, 103.83),
      '宁夏': (38.49, 106.23),
      '青海': (36.62, 101.78),
      '香港': (22.32, 114.17),
      '澳门': (22.20, 113.54),
      '台湾': (25.04, 121.56),
    };
    final result = await lookupRegions([...cities.values, (48.86, 2.35)]);
    expect(cities, hasLength(34));
    expect(result, [...cities.keys, null]);
  });

  test('同省不同城市合并，保留单张足迹，按最近拍摄时间排序', () async {
    final regions = await FootprintRepository().group([
      (item: _item('a', 2), lat: 23.13, lng: 113.26),
      (item: _item('b', 1), lat: 39.90, lng: 116.4),
      (item: _item('c', 3, video: true), lat: 22.54, lng: 114.06),
    ]);
    expect(regions.map((e) => e.name), ['广东', '北京']);
    final gd = regions.first;
    expect(gd.photos, 1);
    expect(gd.videos, 1);
    expect(gd.captions, {'a': '广州', 'c': '深圳'});
    expect(gd.firstVisit.day, 2);
    expect(gd.lastVisit.day, 3);
    expect(gd.coverItems.first.id, 'c');
    expect(regions.last.total, 1);
  });

  test('定位到州和直辖市区县，邻近深圳的东莞照片单独分组', () async {
    final places = await lookupPlaces([
      (25.61, 100.27),
      (25.04, 102.71),
      (30.05, 101.96),
      (23.02, 113.75),
      (39.96, 116.30),
    ]);
    expect(places.map((p) => p.city), ['大理', '昆明', '甘孜', '东莞', '海淀区']);
    expect(
      await FootprintRepository.describeLocation(23.02, 113.75),
      '广东 · 东莞',
    );
  });

  testWidgets('窄屏足迹左右交替，滚动后可打开地区相册', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const pm = MethodChannel('com.fluttercandies/photo_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pm, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(pm, null));
    tester.view.physicalSize = const Size(320, 580);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(thumbCache.clear);
    final items = [
      _item('0', 1, width: 600, height: 1200),
      _item('1', 2, video: true, width: 1200, height: 600),
    ];
    for (final m in items) {
      thumbCache.put(m.id, 2048, makePhoto());
    }
    final regions = [
      for (final name in ['广东', '黑龙江', '江苏', '青海'])
        FootprintRegion(
          name: name,
          items: items,
          captions: const {'0': '城南', '1': '城北'},
          photos: 1,
          videos: 1,
          coverItems: items,
          firstVisit: items.first.createdAt,
          lastVisit: items.last.createdAt,
        ),
    ];
    final bin = TrashBin();
    await bin.load();
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            PreviewLibrary(trash: bin, changed: () {}, child: child!),
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: JourneyTimeline(regions: regions, onRefresh: () async {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('广东')).dx,
      lessThan(tester.getCenter(find.text('黑龙江')).dx),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('青海'));
    await tester.pumpAndSettle();
    expect(find.text('2 条回忆'), findsOneWidget);
    expect(find.text('全部'), findsNWidgets(2));
    expect(find.text('青海的春天'), findsOneWidget);
    final sheet = find.byType(BottomSheet);
    final tiles = find.descendant(of: sheet, matching: find.byType(MediaThumb));
    Future<void> filter(String name) async {
      await tester.tap(find.byTooltip('筛选照片和视频'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    Future<void> place(String name) async {
      await tester.tap(find.descendant(of: sheet, matching: find.text(name)));
      await tester.pumpAndSettle();
    }

    expect(tiles, findsNWidgets(2));
    expect(
      tester.getSize(tiles.at(0)).height,
      greaterThan(tester.getSize(tiles.at(1)).height),
    );
    await tester.tap(tiles.first);
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    final frame = tester.getRect(
      find.descendant(
        of: find.byType(VideoViewerPage),
        matching: find.byType(MediaThumb),
      ),
    );
    final badge = tester.getRect(find.byType(MediaInfo));
    expect(badge.top - frame.top, closeTo(12, .01));
    expect(frame.right - badge.right, closeTo(14, .01));
    await tester.drag(find.byType(PageView), const Offset(240, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.byType(VideoViewerPage), findsNothing);
    await tester.drag(find.byType(PageView), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(tiles, findsNWidgets(2));
    await tester.tap(tiles.last);
    await tester.pumpAndSettle();
    expect(find.byType(VideoViewerPage), findsOneWidget);
    await tester.drag(find.byType(VideoViewerPage), const Offset(0, 160));
    await tester.pumpAndSettle();
    expect(find.byType(VideoViewerPage), findsNothing);
    await filter('1 段视频');
    expect(tiles, findsOneWidget);
    expect(tester.widget<MediaThumb>(tiles).item.isVideo, isTrue);
    await filter('1 张照片');
    expect(tiles, findsOneWidget);
    expect(tester.widget<MediaThumb>(tiles).item.isVideo, isFalse);
    await place('城北');
    expect(find.text('在城北的那一刻'), findsOneWidget);
    expect(tiles, findsNothing);
    await tester.tap(find.text('看看全部回忆'));
    await tester.pumpAndSettle();
    expect(tester.widget<MediaThumb>(tiles).item.id, '1');
    await tester.tap(find.byTooltip('整理当前回忆'));
    await tester.pumpAndSettle();
    expect(find.text('还剩 1 条回忆'), findsOneWidget);
    await tester.tap(find.byTooltip('待删'));
    await tester.pumpAndSettle();
    expect(bin.ids, ['1']);
    await tester.tap(find.text('回到足迹'));
    await tester.pumpAndSettle();
    expect(tester.widget<MediaThumb>(tiles).item.id, '1');
    await place('城南');
    await tester.tap(find.byTooltip('整理当前回忆'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('收藏'));
    await tester.pumpAndSettle();
    expect(await FavoriteStore.load(), ['0']);
    await tester.tap(find.byTooltip('返回足迹详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭足迹详情'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('足迹地图可加载高清底图、飞跃省份并从气泡直达子地点回忆', (tester) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(thumbCache.clear);
    final items = [
      _item('m1', 10, width: 1200, height: 900),
      _item('m2', 11, width: 1200, height: 900),
    ];
    for (final m in items) {
      thumbCache.put(m.id, 2048, makePhoto());
    }
    final yn = FootprintRegion(
      name: '云南',
      items: items,
      captions: const {'m1': '大理', 'm2': '大理'},
      photos: 2,
      videos: 0,
      coverItems: items,
      firstVisit: items.first.createdAt,
      lastVisit: items.last.createdAt,
    );
    final bin = TrashBin();
    await bin.load();
    await tester.runAsync(loadMapAtlas);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            PreviewLibrary(trash: bin, changed: () {}, child: child!),
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: JourneyMap(regions: [yn], topInset: 80, onRefresh: () async {}),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('全部'), findsOneWidget);
    expect(find.text('云南'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.byTooltip('切换离线矢量图'), findsNothing);

    // 点击省份胶囊平滑飞跃
    await tester.tap(find.text('云南'));
    await tester.pump(const Duration(milliseconds: 520));

    // 点击聚合气泡直接进入云南·大理的详情弹窗
    await tester.tap(find.text('2'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('在大理的 2 个瞬间'), findsOneWidget);
    final drawer = find.byType(DraggableScrollableSheet);
    final height = tester.getSize(drawer).height;
    await tester.drag(find.text('在大理的 2 个瞬间'), const Offset(0, -210));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getSize(drawer).height, greaterThan(height));
    await tester.drag(find.text('在大理的 2 个瞬间'), const Offset(0, 445));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getSize(drawer).height, lessThan(height));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('高分屏放大到街道级仍显示地图，瓦片失败不重置相机', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(loadMapAtlas);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: JourneyMap(
            topInset: 80,
            regions: const [],
            onRefresh: () async {},
          ),
        ),
      ),
    );
    await tester.pump();
    final map = tester.widget<fm.FlutterMap>(find.byType(fm.FlutterMap));
    final layer = tester.widget<fm.TileLayer>(find.byType(fm.TileLayer));
    final zoom = map.options.maxZoom!;
    expect(layer.maxZoom, greaterThanOrEqualTo(zoom));
    expect(layer.maxNativeZoom, greaterThanOrEqualTo(zoom));
    final controller = map.mapController!;
    controller.move(controller.camera.center, zoom);
    // Widget tests return HTTP 400 for all network requests.
    for (var i = 0; i < 7; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(fm.TileLayer), findsOneWidget);
    expect(controller.camera.zoom, zoom);
    expect(find.byTooltip('切换离线矢量图'), findsNothing);
    expect(find.byTooltip('切换高清地图'), findsNothing);
    expect(find.byTooltip('放大'), findsOneWidget);
    expect(find.byTooltip('缩小'), findsOneWidget);
    expect(find.byTooltip('查看全部足迹'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  test('WGS-84 转 GCJ-02 坐标系国内精确纠偏，海外坐标保持原值不偏移', () {
    // 北京天安门 WGS-84 (39.9087, 116.3975) -> GCJ-02 约 (39.9101, 116.4037)
    final bj = wgs84ToGcj02(39.9087, 116.3975);
    expect(bj.$1, closeTo(39.9101, 0.0005));
    expect(bj.$2, closeTo(116.4037, 0.0005));

    // 上海东方明珠 WGS-84 (31.2397, 121.4998) -> GCJ-02 约 (31.2378, 121.5044)
    final sh = wgs84ToGcj02(31.2397, 121.4998);
    expect(sh.$1, closeTo(31.2378, 0.0006));
    expect(sh.$2, closeTo(121.5044, 0.0006));

    // 海外坐标（巴黎、纽约）绝不误偏
    expect(wgs84ToGcj02(48.8566, 2.3522), (48.8566, 2.3522));
    expect(wgs84ToGcj02(40.7128, -74.0060), (40.7128, -74.0060));
  });

  test('足迹分组保留每张照片原始 GPS 坐标供地图精准落点', () async {
    final regions = await FootprintRepository().group([
      (item: _item('hz1', 1), lat: 30.2590, lng: 120.1489), // 杭州西湖
      (item: _item('hz2', 2), lat: 30.2412, lng: 120.1014), // 杭州灵隐寺
    ]);
    expect(regions.single.name, '浙江');
    expect(regions.single.coordinates['hz1'], (30.2590, 120.1489));
    expect(regions.single.coordinates['hz2'], (30.2412, 120.1014));
  });

  testWidgets('同城多点位气泡精准展示该点位照片并可切换查看全城', (tester) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(thumbCache.clear);
    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 深圳共 10 张：宝安 2 张，龙岗 8 张（相距约 38km，放大后各自独立成气泡）
    final baoan = [
      _item('ba1', 1, width: 1200, height: 900),
      _item('ba2', 2, width: 1200, height: 900),
    ];
    final longgang = [
      for (var i = 0; i < 8; i++)
        _item('lg$i', 3 + i, width: 1200, height: 900),
    ];
    final all = [...baoan, ...longgang];
    for (final m in all) {
      thumbCache.put(m.id, 2048, makePhoto());
    }
    final gd = FootprintRegion(
      name: '广东',
      items: all,
      captions: {for (final m in all) m.id: '深圳'},
      coordinates: {
        for (final m in baoan) m.id: (22.555, 113.884),
        for (final m in longgang) m.id: (22.721, 114.247),
      },
      photos: 10,
      videos: 0,
      coverItems: all.take(3).toList(),
      firstVisit: all.first.createdAt,
      lastVisit: all.last.createdAt,
    );

    final bin = TrashBin();
    await bin.load();
    await tester.runAsync(loadMapAtlas);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            PreviewLibrary(trash: bin, changed: () {}, child: child!),
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: JourneyMap(regions: [gd], topInset: 80, onRefresh: () async {}),
        ),
      ),
    );
    await tester.pump();
    // 飞跃至广东（测试飞行冻结与结束后精准展开）
    await tester.tap(find.text('广东'));
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 420));
    await tester.pump(const Duration(milliseconds: 100));

    // 确认宝安（2）和龙岗（8）已裂开为两个独立气泡
    expect(find.text('2'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);

    // 点击宝安显示「2」的缩略图气泡：只显示这 2 张，而不是深圳全部 10 张
    await tester.tap(find.text('2'));
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump(const Duration(milliseconds: 300));

    final sheet = find.byType(BottomSheet);
    final tiles = find.descendant(of: sheet, matching: find.byType(MediaThumb));
    expect(find.text('在深圳的 2 个瞬间'), findsOneWidget);
    expect(find.text('2 条回忆'), findsOneWidget);
    expect(find.text('当前点位 (2)'), findsOneWidget);
    expect(tiles, findsNWidgets(2));

    // 点击顶部「深圳」胶囊可一键切换查看深圳全部 10 张回忆
    await tester.tap(find.descendant(of: sheet, matching: find.text('深圳')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('在深圳的 10 个瞬间'), findsOneWidget);
    expect(find.text('10 条回忆'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭足迹详情'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('足迹与地图穿云切换全程顶栏稳固在原位且缩放层受 ClipRect 裁剪不穿帮', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const journeyChannel = MethodChannel('cn.fanpian/index');
    const pmChannel = MethodChannel('com.fluttercandies/photo_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pmChannel, (call) async {
      if (call.method == 'requestPermissionExtend' ||
          call.method == 'getPermissionState') {
        return 3; // PermissionState.authorized
      }
      return null;
    });
    messenger.setMockMethodCallHandler(journeyChannel, (call) async {
      if (call.method == 'page') {
        final args = call.arguments as Map;
        if (args['before'] != null) return {'before': null};
        return {
          'before': '0',
          'reused': 1,
          'items': [
            {
              'id': 'p1',
              'video': false,
              'created': DateTime(2026, 3, 15).millisecondsSinceEpoch,
              'modified': 1,
              'width': 1200,
              'height': 900,
              'duration': 0,
              'orientation': 0,
              'bytes': 4000,
              'area': '广东',
              'caption': '深圳',
              'lat': 22.55,
              'lng': 114.05,
            },
          ],
        };
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(journeyChannel, null);
      messenger.setMockMethodCallHandler(pmChannel, null);
    });

    await tester.runAsync(loadMapAtlas);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: const Scaffold(
          body: Padding(
            // 模拟顶部状态栏 SafeArea 留白（44px）
            padding: EdgeInsets.only(top: 44),
            child: FootprintPage(visible: true),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 确认足迹页已加载并存在 ClipRect 裁剪容器
    expect(find.byType(ClipRect), findsAtLeastNWidgets(1));
    final titleDropdown = find.byTooltip('切换足迹与往年');
    expect(titleDropdown, findsOneWidget);
    final initialTop = tester.getTopLeft(titleDropdown).dy;
    expect(initialTop, greaterThanOrEqualTo(44));

    // 点击「地图」触发 1040ms 穿云转场，逐帧采样验证顶栏纹丝不动、绝不冲进状态栏
    await tester.tap(find.text('地图'));
    for (final stepMs in [150, 200, 210, 200, 320]) {
      await tester.pump(Duration(milliseconds: stepMs));
      final topDuringFlight = tester.getTopLeft(titleDropdown).dy;
      expect(
        topDuringFlight,
        closeTo(initialTop, 0.5),
        reason: '穿云切换中途顶栏发生了偏移或放大溢出',
      );
      expect(topDuringFlight, greaterThanOrEqualTo(44));
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  test('泉州、惠州等沿海及省界抽稀盲区精准归属最近城市，海外与台湾匹配最近城市不落经纬度', () async {
    final samples = <({String label, double lat, double lng, String expected})>[
      (label: '泉州市区', lat: 24.874, lng: 118.675, expected: '福建 · 泉州'),
      (label: '泉州浔埔村', lat: 24.863, lng: 118.650, expected: '福建 · 泉州'),
      (label: '泉州石狮黄金海岸', lat: 24.716, lng: 118.742, expected: '福建 · 泉州'),
      (label: '泉州小岞风车岛', lat: 24.974, lng: 119.017, expected: '福建 · 泉州'),
      (label: '惠州大亚湾', lat: 22.711, lng: 114.533, expected: '广东 · 惠州'),
      (label: '惠州海龟湾近海', lat: 22.540, lng: 114.892, expected: '广东 · 惠州'),
      (label: '珠海情侣路海边', lat: 22.265, lng: 113.588, expected: '广东 · 珠海'),
      (label: '厦门鼓浪屿', lat: 24.447, lng: 118.067, expected: '福建 · 厦门'),
      (label: '高雄西子湾', lat: 22.626, lng: 120.263, expected: '台湾 · 高雄'),
      (label: '冲绳海滩', lat: 26.212, lng: 127.679, expected: '冲绳'),
      (label: '巴黎铁塔', lat: 48.858, lng: 2.294, expected: '巴黎'),
    ];
    for (final s in samples) {
      final desc = await FootprintRepository.describeLocation(s.lat, s.lng);
      expect(desc, s.expected, reason: '${s.label} 不应退回经纬度');
    }

    // 分组层面：泉州、惠州沿海照片应归入福建/广东，绝不分裂出经纬度卡片
    final regions = await FootprintRepository().group([
      (item: _item('qz1', 4), lat: 24.874, lng: 118.675),
      (item: _item('qz2', 5), lat: 24.974, lng: 119.017),
      (item: _item('hz1', 6), lat: 22.540, lng: 114.892),
    ]);
    expect(regions.map((r) => r.name).toSet(), {'广东', '福建'});
    final fj = regions.firstWhere((r) => r.name == '福建');
    final gd = regions.firstWhere((r) => r.name == '广东');
    expect(fj.captions, {'qz1': '泉州', 'qz2': '泉州'});
    expect(gd.captions, {'hz1': '惠州'});
  });

  test('缓存升级透传已有 lat/lng 时零 EXIF 读取直接重算地名并保存', () async {
    const channel = MethodChannel('cn.fanpian/index.migrate_test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var locationsCalls = 0;
    final saved = <List<String>>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'page':
          if (call.arguments['before'] != null) {
            return {'before': null, 'reused': 0, 'items': []};
          }
          return {
            'before': '10',
            'reused': 0,
            'items': [
              {
                'id': '10',
                'video': false,
                'created': DateTime(2026, 4, 1).millisecondsSinceEpoch,
                'modified': 1,
                'width': 1200,
                'height': 900,
                'duration': 0,
                'orientation': 0,
                'bytes': 4000,
                'version': 'geo4:1:4000:1:false',
                'lat': 24.874,
                'lng': 118.675,
              },
            ],
          };
        case 'locations':
          locationsCalls++;
          return <String, List<Object?>>{};
        case 'save':
          for (final r in (call.arguments['rows'] as List)) {
            saved.add(List<String>.from(r as List));
          }
          return null;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final regions = await FootprintRepository(channel: channel).scan();
    expect(locationsCalls, 0);
    expect(regions.single.name, '福建');
    expect(regions.single.captions['10'], '泉州');
    expect(saved.single[2], '福建');
    expect(saved.single[3], '泉州');
  });
}
