import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fanpian/data/repositories/progress_store.dart';
import 'package:fanpian/data/repositories/trash_bin.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('TrashBin', () {
    test('加入与还原', () async {
      final bin = TrashBin();
      await bin.load();
      expect(bin.count, 0);

      await bin.add('a', sizeBytes: 100);
      await bin.add('b', sizeBytes: 200);
      expect(bin.count, 2);
      expect(bin.totalBytes, 300);
      expect(bin.contains('a'), isTrue);

      await bin.restore('a');
      expect(bin.count, 1);
      expect(bin.contains('a'), isFalse);
    });

    test('重复加入同一 id 不重复计数', () async {
      final bin = TrashBin();
      await bin.load();
      await bin.add('a', sizeBytes: 100);
      await bin.add('a', sizeBytes: 100);
      expect(bin.count, 1);
    });

    test('持久化：新实例能读回', () async {
      final bin = TrashBin();
      await bin.load();
      await bin.add('x', sizeBytes: 512, title: 'IMG_1.jpg');

      final bin2 = TrashBin();
      await bin2.load();
      expect(bin2.count, 1);
      expect(bin2.items.first.id, 'x');
      expect(bin2.items.first.sizeBytes, 512);
    });

    test('物理删除成功后移出待删箱', () async {
      final bin = TrashBin();
      await bin.load();
      await bin.add('a');
      await bin.add('b');
      await bin.removeDeleted(['a']);
      expect(bin.count, 1);
      expect(bin.contains('b'), isTrue);
    });

    test('超过保留期的项会被清理', () async {
      SharedPreferences.setMockInitialValues({
        'trash_bin_v1':
            '[{"id":"old","at":${DateTime.now().subtract(const Duration(days: 30)).millisecondsSinceEpoch},"size":100}]',
      });
      final bin = TrashBin(retentionDays: 7);
      await bin.load();
      expect(bin.count, 0);
    });
  });

  group('ProgressStore', () {
    test('seen 集合读写', () async {
      const store = ProgressStore();
      expect(await store.loadSeen(), isEmpty);

      await store.addSeen(['a', 'b']);
      final seen = await store.loadSeen();
      expect(seen, containsAll(['a', 'b']));

      await store.addSeen(['c']);
      expect((await store.loadSeen()).length, 3);

      await store.clearSeen();
      expect(await store.loadSeen(), isEmpty);
    });

    test('大型相册跨重启保留全部已看记录', () async {
      const store = ProgressStore();
      final many = List.generate(5200, (i) => 'id$i');
      await store.saveSeen(many.toSet());
      final loaded = await store.loadSeen();
      expect(loaded.length, many.length);
      expect(loaded.contains('id0'), isTrue);
      expect(loaded.contains('id5199'), isTrue);
    });

    test('进度保存与读取', () async {
      const store = ProgressStore();
      final p = OrganizeProgress(
        queueSignature: 'all:newest:300',
        cursor: 42,
        markedIds: ['a', 'b'],
        favIds: ['c'],
        seenIds: {'a', 'b', 'c'},
        filter: 'all',
        sort: 'newest',
        updatedAt: DateTime.now(),
      );
      await store.save(p);

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.cursor, 42);
      expect(loaded.markedCount, 2);
      expect(loaded.seenCount, 3);
      expect(loaded.queueSignature, 'all:newest:300');
    });

    test('清除进度', () async {
      const store = ProgressStore();
      await store.save(
        OrganizeProgress(
          queueSignature: 'x',
          cursor: 1,
          markedIds: const [],
          favIds: const [],
          seenIds: const {},
          filter: 'all',
          sort: 'newest',
          updatedAt: DateTime.now(),
        ),
      );
      await store.clearProgress();
      expect(await store.load(), isNull);
    });

    test('累计删除数读写', () async {
      const store = ProgressStore();
      expect(await store.loadDeletedTotal(), 0);
      await store.saveDeletedTotal(17);
      expect(await store.loadDeletedTotal(), 17);
    });
  });
}
