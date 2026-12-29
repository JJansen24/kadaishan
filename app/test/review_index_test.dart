import 'dart:io';
import 'dart:typed_data';

import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/review_catalog.dart';
import 'package:fanpian/data/repositories/review_index.dart';
import 'package:fanpian/data/repositories/review_protection.dart';
import 'package:fanpian/data/services/review_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'efficient_review_test.dart' show row;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(catalogChannel, null));

  test('在临时目录实际读写索引，增量合并新增、移动及删除，部分授权不读快照', () async {
    final dir = await Directory.systemTemp.createTemp('fanpian-index-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/cache');
    final calls = <int?>[];
    var generation = 10;
    var version = 'one';
    var ids = [3, 2, 1];
    messenger.setMockMethodCallHandler(catalogChannel, (call) async {
      if (call.method == 'catalogStamp') {
        return {'version': version, 'generation': generation};
      }
      if (call.method == 'catalogIds') return Int64List.fromList(ids);
      if (call.method != 'page') throw StateError(call.method);
      if (call.arguments['before'] != null) return [];
      final since = call.arguments['since'] as int?;
      calls.add(since);
      return [
        for (final id in since == null ? ids : [4, 3])
          {
            ...row(id),
            'title': '$id.jpg',
            'orientation': 90,
            'width': 650,
            'height': 400,
            'album': generation == 11 && id == 3 ? 'changed' : 'original',
          },
      ];
    });
    Future<List<CatalogEntry>> read({bool full = true}) =>
        ReviewIndex(cacheFile: file)
            .read(fullAccess: full, onProgress: (_) => true);
    final first = await read();
    expect(file.existsSync(), isTrue);
    final cached = await read();
    expect(calls, [null]);
    expect(cached.first.item.title, '3.jpg');
    expect(
      cached.first.item.orientatedAspectRatio,
      first.first.item.orientatedAspectRatio,
    );
    ids = [4, 3, 1];
    generation = 11;
    final changes = await read();
    expect(changes.map((e) => e.id), ['4', '3', '1']);
    expect(changes[1].album, 'changed');
    expect(changes.last.album, 'original');
    expect(calls, [null, 10]);
    ids = [1];
    expect((await read(full: false)).single.id, '1');
    expect(calls, [null, 10, null]);
    version = 'new';
    expect((await read()).single.id, '1');
    await file.writeAsString('truncated');
    expect((await read()).single.id, '1');
    expect(calls, [null, 10, null, null, null]);
  });

  test('自定义条件取交集，类型取并集，严格大小边界，保护和已看项目不出现', () async {
    final now = DateTime(2025);
    final catalog = ReviewCatalog(
      [
        for (var i = 1; i <= 9; i++)
          CatalogEntry(
            MediaItem.fromStore(
              row(i, video: i.isEven, size: i == 3 ? 100 << 20 : 101 << 20),
            ),
            album: i == 4 ? 'other' : 'wx',
            kind: i == 5
                ? null
                : i.isEven
                ? 'recording'
                : 'screenshot',
          ),
      ],
      favorites: {'6'},
      protectedAlbums: {},
      reviewed: (id) => id == '7',
      pending: (id) => id == '8' || id == '9',
      now: now,
    );
    const rule = ReviewRule(
      id: 'x',
      name: '微信存档',
      album: 'wx',
      period: RulePeriod.older180,
      filters: {MediaFilter.recording, MediaFilter.screenshot},
      overMB: 100,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(await ReviewRule.save(prefs, [rule]), isTrue);
    await prefs.reload();
    final restored = ReviewRule.load(prefs).single;
    final bucket = restored.match(catalog, now);
    expect(bucket.title, '微信存档');
    expect(bucket.entries.map((e) => e.id), ['1', '2']);
    expect(
      const ReviewRule(id: 'missing', album: 'lost').match(catalog, now).total,
      0,
    );
    expect(
      const ReviewRule(
        id: 'week',
        period: RulePeriod.week,
      ).match(catalog, now).total,
      0,
    );
    expect(await ReviewRule.save(prefs, []), isTrue);
    expect(ReviewRule.load(prefs), isEmpty);
  });
}
