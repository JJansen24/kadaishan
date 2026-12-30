import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/features/albums/view/smart_library_page.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/widgets/media_thumb.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'efficient_review_test.dart' show row;
import 'similarity_test.dart' show makePhoto;

import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/review_catalog.dart';
import 'package:fanpian/data/services/blur_scan.dart';
import 'package:fanpian/data/services/library_search.dart';
import 'package:fanpian/data/services/smart_review.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

CatalogEntry sample(
  String id, {
  String? kind,
  bool video = false,
  int month = 7,
}) => CatalogEntry(
  MediaItem.fromStore({
    'id': id,
    'video': video,
    'width': 1080,
    'height': 1920,
    'duration': video ? 6000 : 0,
    'created': DateTime(2025, month, 7, 20).millisecondsSinceEpoch,
    'modified': 123,
    'orientation': 0,
    'title': 'IMG_$id.jpg',
    'bytes': 1024,
  }),
  kind: kind,
  folder: 'Camera',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const journey = MethodChannel('cn.fanpian/index');
  tearDown(() {
    messenger.setMockMethodCallHandler(blurChannel, null);
    messenger.setMockMethodCallHandler(journey, null);
  });
  test('相对时间条件按打开日期重新计算，兼容季节、月份与媒体筛选', () {
    final photo = sample('1');
    final q = LibraryQuery('去年夏天的照片', now: DateTime(2026));
    expect(q.terms, isEmpty);
    expect(q.accepts(photo, false), isTrue);
    expect(q.accepts(sample('2', video: true), false), isFalse);
    expect(q.accepts(sample('3', month: 9), false), isFalse);
    expect(
      LibraryQuery('去年夏天', now: DateTime(2027)).accepts(photo, false),
      isFalse,
    );
    expect(LibraryQuery('2025年7月 收藏').accepts(photo, true), isTrue);
    expect(LibraryQuery('冬季').accepts(sample('2', month: 12), false), isTrue);
  });
  test('只读已有地点与主题，组合检索，并保留旧宠物分类', () async {
    final s = LibrarySearch([
      sample('1'),
      sample('2'),
      sample('3', video: true),
    ]);
    messenger.setMockMethodCallHandler(journey, (call) async {
      expect(call.method, 'places');
      expect(
        call.arguments['rows']['1'],
        '123:1024:${s.entries.first.item.createdAt.millisecondsSinceEpoch}:false',
      );
      return {'1': '广东 深圳', '3': '深圳'};
    });
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      expect(call.method, anyOf('insights', 'textIndex'));
      return call.method == 'insights'
          ? {'1': 'photo|2|normal|猫咪|pet', '2': 'photo|2|normal|pet'}
          : <String, String>{};
    });
    await s.load();
    Future<List<String>> ids(String q) async =>
        (await s.find(q, () => true)).map((e) => e.id).toList();
    expect(await ids('2025年夏天 深圳 猫咪'), ['1']);
    expect(await ids('2025年夏天深圳的猫咪'), ['1']);
    expect(await ids('深圳 视频'), ['3']);
    expect(await ids('宠物'), ['1', '2']);
    expect(await ids('camera img_2'), ['2']);
    expect(s.needs(s.entries.first, false), isFalse);
    expect(s.needs(s.entries[1], false), isTrue);
    expect(s.needs(s.entries[2], false), isFalse);
    expect(await s.find('照片', () => false), isEmpty);
  });
  test('截图文字匹配须同时满足文件版本、可访问范围和日期，暂停后只补漏', () async {
    final s = LibrarySearch([
      sample('1', kind: 'screenshot'),
      sample('2', kind: 'screenshot'),
      sample('3'),
    ]);
    final reads = <String>[];
    final records = {'1': '过期', '4': '不可访问'};
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      switch (call.method) {
        case 'textRead':
          final row = (call.arguments['rows'] as Map).entries.single;
          reads.add(row.key);
          records[row.key] = row.value;
          return [row.key];
        case 'textClose':
          return null;
        case 'textIndex':
          return records;
        case 'textClear':
          records.clear();
          return null;
        default:
          fail(call.method);
      }
    });
    s.words.addAll(records);
    Future<List<MediaItem>> hits(String q) => s.find(q, () => true);
    expect(await hits('快递'), isEmpty);
    await s.analyze(true, (done, total) {
      if (done == 1) s.pause();
    });
    expect(reads, ['1']);
    expect(s.words['1'], SmartScan.version(s.entries.first));
    expect(await hits('2024年 快递'), isEmpty);
    expect((await hits('2025年 快递')).single.id, '1');
    await s.analyze(true, (_, _) {});
    expect(reads, ['1', '2']);
    await s.clearText();
    expect(await hits('快递'), isEmpty);
    expect(s.words, isEmpty);
  });

  testWidgets('相簿保存查询后，重进页面自动匹配新照片，不触发识别', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const pm = MethodChannel('com.fluttercandies/photo_manager');
    const catalog = MethodChannel('cn.fanpian/catalog');
    addTearDown(() {
      messenger.setMockMethodCallHandler(pm, null);
      messenger.setMockMethodCallHandler(catalog, null);
    });
    var count = 1;
    messenger.setMockMethodCallHandler(pm, (call) async => 3);
    messenger.setMockMethodCallHandler(catalog, (call) async {
      if (call.method != 'page') return null;
      if (call.arguments['before'] != null) return [];
      return [for (var i = 1; i <= count; i++) row(i)];
    });
    messenger.setMockMethodCallHandler(
      journey,
      (call) async => <String, String>{},
    );
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      expect(call.method, anyOf('textIndex', 'insights'));
      return <String, String>{};
    });
    for (final id in ['1', '2']) {
      thumbCache.put(id, 2048, makePhoto());
    }
    final page = MaterialApp(
      theme: AppTheme.build(AppColors.light),
      home: const SmartLibraryPage(),
    );
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2024年 截图');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.byType(MediaThumb), findsOneWidget);
    await tester.tap(find.text('存为相簿'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    count++;
    await tester.pumpWidget(page);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2024年 截图'));
    await tester.pumpAndSettle();
    expect(find.byType(MediaThumb), findsNWidgets(2));
    expect(find.text('移除条件'), findsOneWidget);
  });
}
