import 'package:flutter/services.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/footprint_repository.dart';
import 'package:fanpian/data/services/region_lookup.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/footprint/widgets/journey_timeline.dart';
import 'package:fanpian/widgets/media_thumb.dart';
import 'package:flutter_test/flutter_test.dart';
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

  testWidgets('窄屏足迹左右交替，滚动后可打开地区相册', (tester) async {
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
    await tester.pumpWidget(
      MaterialApp(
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
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('图片'), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);
    final tiles = find.byType(MediaThumb);
    expect(tiles, findsNWidgets(2));
    expect(
      tester.getSize(tiles.at(0)).height,
      greaterThan(tester.getSize(tiles.at(1)).height),
    );
    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(tiles, findsOneWidget);
    expect(tester.widget<MediaThumb>(tiles).item.isVideo, isTrue);
    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();
    expect(tiles, findsOneWidget);
    expect(tester.widget<MediaThumb>(tiles).item.isVideo, isFalse);
    expect(tester.takeException(), isNull);
  });
}
