import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/review_catalog.dart';
import 'package:fanpian/data/services/blur_scan.dart';
import 'package:fanpian/data/services/smart_review.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'efficient_review_test.dart' show row;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 18);
  late ReviewPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = ReviewPreferences(await SharedPreferences.getInstance());
  });
  CatalogEntry entry(
    int id, {
    int ms = 0,
    String? kind,
    int added = 0,
    String? title,
  }) => CatalogEntry(
    MediaItem.fromStore({
      ...row(id, video: ms > 0),
      'duration': ms,
      'title': title,
    }),
    album: id == 99 ? 'locked' : 'a',
    kind: kind,
    added: added,
  );
  SmartPlan plan(
    List<CatalogEntry> entries, [
    Map<String, String> values = const {},
  ]) => SmartPlan(
    ReviewCatalog(
      entries,
      favorites: {'98'},
      protectedAlbums: {'locked'},
      reviewed: (id) => id == '97',
      pending: (id) => id == '96',
      now: now,
    ),
    values,
    prefs,
    now,
  );

  test('保护相簿、收藏、待删、已看都不分析，刚导入的旧文件不进今日建议', () {
    final p = plan([
      for (var i = 96; i < 100; i++) entry(i, ms: 1000),
      entry(1, ms: 2222, added: now.millisecondsSinceEpoch ~/ 1000),
      entry(2, ms: 2500),
    ]);
    expect(p.kinds.keys, unorderedEquals(['1', '2']));
    expect(p.daily.entries.single.id, '2');
  });
  test('凭证、猫狗只供主动查看，纯黑与低细节区分，分类互斥', () {
    final p = plan(
      [
        entry(1, kind: 'screenshot'),
        entry(2),
        entry(3),
        entry(4),
        entry(5, kind: 'screenshot', title: '付款码.png'),
        entry(6),
      ],
      {
        '1': 'receipt',
        '2': 'photo|12|under|pet',
        '3': 'photo|-1.0|black|other',
        '4': 'photo|13|ok|other',
        '5': 'qr',
        '6': 'photo|25|ok|unknown',
      },
    );
    expect(p.buckets[SuggestionKind.receipts]!.total, 2);
    expect(p.kinds['2'], SuggestionKind.pets);
    expect(p.kinds['3'], SuggestionKind.black);
    expect(p.daily.entries.map((e) => e.id), ['3', '4']);
  });
  test('每日建议最多12项，每类最多4项，返回后保留当日进度，隔天恢复', () async {
    final rows = [
      for (var i = 1; i <= 6; i++) ...[
        entry(i, ms: 2500),
        entry(10 + i, kind: 'gif'),
        entry(20 + i, kind: 'screenshot'),
        entry(30 + i, kind: 'recording', ms: 5000),
      ],
    ];
    final p = plan(rows);
    expect(p.daily.total, 12);
    expect(p.daily.entries.where((e) => e.item.durationMs == 2500).length, 4);
    await prefs.recordToday(now, 11, offered: 12);
    expect(plan(rows).daily.total, 1);
    await prefs.recordToday(now, 1, offered: 1);
    expect(plan(rows).daily.total, 0);
    expect(prefs.progress(now.add(const Duration(days: 1))).handled, 0);
  });
  test('少推荐仅影响每日建议，保留偏好可停用或重置', () async {
    const k = SuggestionKind.short;
    final rows = [entry(1, ms: 1000)];
    await prefs.snooze(k, now);
    expect(plan(rows).daily.total, 0);
    expect(plan(rows).buckets[k]!.total, 1);
    expect(prefs.quiet(k, now.add(const Duration(days: 7))), false);
    await prefs.snooze(k, null);
    for (var i = 0; i < 2; i++) {
      await prefs.feedback(k, kept: 3, marked: 0);
    }
    expect(plan(rows).daily.total, 0);
    await prefs.enable(false);
    expect(plan(rows).daily.total, 1);
    await prefs.enable(true);
    await prefs.reset();
    expect(prefs.weight(k), 0);
  });
  test('视频三次采样都相似且时长接近才分组，组内保留一份', () {
    const v = 'video|123456789|32554981|2147483647';
    final p = plan(
      [
        entry(1, ms: 5100),
        entry(2, ms: 4900),
        entry(3, ms: 4900),
        entry(4, ms: 6200),
        entry(5, ms: 4900),
        entry(6, ms: 4900),
      ],
      {
        '1': v,
        '2': v,
        '3': 'video|123456789|32554981|123456',
        '4': v,
        '5': 'video|0|0|0',
        '6': 'video|0|0|0',
      },
    );
    expect(p.similar.keep, {'1'});
    expect(p.similar.group.keys, unorderedEquals(['1', '2']));
    expect(p.daily.entries, isEmpty);
  });
  test('择优理由匹配画质，缺失时不使用部分结果', () {
    final rows = [entry(1).item, entry(2).item];
    final values = {'1': 'photo|12|ok|other', '2': 'photo|220|ok|other'};
    final best = PhotoAssessment.bestOf(rows, values)!;
    expect(best.index, 1);
    expect(best.reason, '细节更清晰');
    expect(best.score, inInclusiveRange(0, 100));
    values['1'] = 'photo|220|over|other';
    expect(PhotoAssessment.bestOf(rows, values)!.reason, '曝光更均衡');
    values.remove('2');
    expect(PhotoAssessment.bestOf(rows, values), isNull);
  });
  test('暂停后不再派发新批次，续扫只请求未命中项', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final cache = <String, String>{};
    final ids = <String>[];
    messenger.setMockMethodCallHandler(blurChannel, (call) async {
      if (call.method == 'finishSmart') return null;
      if (call.method == 'insights') return cache;
      final keys = (call.arguments['rows'] as Map).keys.cast<String>();
      ids.addAll(keys);
      final batch = {for (final id in keys) id: 'screen'};
      cache.addAll(batch);
      return batch;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(blurChannel, null));
    final rows = [for (var i = 1; i < 10; i++) entry(i, kind: 'screenshot')];
    final first = SmartScan();
    await first.read(rows, {}, cached: false, progress: (_, _) => first.stop());
    expect(ids.length, 3);
    final next = SmartScan();
    final values = <String, String>{};
    await next.read(rows, values, cached: true, progress: (_, _) {});
    await next.read(
      rows.where((e) => !values.containsKey(e.id)).toList(),
      values,
      cached: false,
      progress: (_, _) {},
    );
    expect(ids, rows.map((e) => e.id));
  });
}
