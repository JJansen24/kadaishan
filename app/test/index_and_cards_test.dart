import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/media_repository.dart';
import 'package:fanpian/data/repositories/progress_store.dart';
import 'package:fanpian/data/repositories/similar_repository.dart';
import 'package:fanpian/data/services/fingerprint_index.dart';
import 'package:fanpian/data/services/media_permission_service.dart';
import 'package:fanpian/data/services/similarity.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/organize/organize_controller.dart';
import 'package:fanpian/features/organize/widgets/report_sheet.dart';
import 'package:fanpian/features/organize/widgets/swipe_card_stack.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'similarity_test.dart' show makePhoto;

MediaItem photo(String id, {int modified = 12345}) => MediaItem.fromAsset(
  AssetEntity(
    id: id,
    typeInt: 1,
    width: 1024,
    height: 1024,
    createDateSecond: 123,
    modifiedDateSecond: modified,
  ),
);

class _Library extends MediaRepository {
  _Library(this.items);
  final List<MediaItem> items;
  int pages = 0;
  @override
  Future<MediaAccess> ensurePermission() async => MediaAccess.granted;
  @override
  Future<AssetPathEntity?> resolveAllPath({
    MediaFilter filter = MediaFilter.all,
    SortMode sort = SortMode.newest,
    int days = 0,
  }) async => AssetPathEntity(id: 'all', name: '全部', isAll: true);
  @override
  Future<List<MediaItem>> page({
    required AssetPathEntity path,
    required int page,
  }) async {
    pages++;
    return items.skip(page * pageSize).take(pageSize).toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('64 位指纹使用无符号位计数', () {
    expect(PerceptualHash.distance(-1, 0), 64);
    expect(PerceptualHash.distance(1 << 63, 0), 1);
    expect(PerceptualHash.distance(0xaaaaaaaaaaaaaaaa, 0), 32);
  });

  test('分段检索按差分指纹和宽高比复核，组间不重复', () {
    PhotoSignature entry(
      String id, {
      int d = 1,
      double ratio = 1.0,
      int p = 1,
    }) => (id: id, hash: (pHash: p, dHash: d), ratio: ratio, time: 0);
    final groups = matchPhotos([
      entry('a'),
      entry('b', p: 3),
      entry('c', d: -1),
      entry('d', ratio: 1.8),
    ]);
    expect(groups.single.members, ['a', 'b']);
    final crowded = matchPhotos(List.generate(28, (i) => entry('$i')));
    final ids = crowded.expand((g) => g.members);
    expect(ids.toSet().length, ids.length);
    expect(crowded.every((g) => g.size <= 9), isTrue);
  });

  test('重启后复用指纹，仅重算变化项，损坏索引自动重建', () async {
    final directory = await Directory.systemTemp.createTemp('fp-test-');
    addTearDown(() => directory.delete(recursive: true));
    final repo = _Library([photo('a'), photo('b'), photo('c')]);
    final bytes = makePhoto();
    final reads = <String>[];
    SimilarRepository create() => SimilarRepository(
      repo: repo,
      concurrency: 2,
      index: FingerprintIndex(directory: () async => directory),
      readSample: (m) async {
        reads.add(m.id);
        return bytes;
      },
    );
    final cold = create();
    expect((await cold.scan()).single.count, 3);
    expect(reads.length, 3);
    cold.dispose();
    reads.clear();
    final warm = create();
    expect((await warm.scan(exclude: (id) => id == 'b')).single.count, 2);
    expect(warm.reused, 3);
    expect(reads, isEmpty);
    repo.items[1] = photo('b', modified: 88888);
    await warm.scan();
    expect(reads, ['b']);
    expect(warm.reused, 2);
    warm.dispose();
    await (directory.listSync().single as File).writeAsString('{');
    reads.clear();
    final rebuilt = create();
    await rebuilt.scan();
    expect(reads.length, 3);
    rebuilt.dispose();
  });

  test('取消扫描后，不再领取下一项或覆盖新扫描的结果', () async {
    final first = Completer<Uint8List?>();
    final started = Completer<void>();
    final bytes = makePhoto();
    var reads = 0;
    final scan = SimilarRepository(
      repo: _Library([photo('a'), photo('b')]),
      index: FingerprintIndex(
        directory: () async => throw FileSystemException(),
      ),
      concurrency: 1,
      readSample: (item) async {
        if (++reads == 1) {
          started.complete();
          return first.future;
        }
        return bytes;
      },
    );
    final previous = scan.scan();
    await started.future;
    scan.cancel();
    expect((await scan.scan()).single.count, 2);
    first.complete(bytes);
    expect(await previous, isEmpty);
    expect(reads, 3);
    expect(scan.status.value.progress, 1);
    scan.dispose();
  });

  test('缩略图分档与字节 LRU', () {
    final cache = ThumbCache(maxBytes: 6);
    final a = Uint8List(2), b = Uint8List(3);
    cache.put('a', 120, a);
    cache.put('a', 720, b);
    expect(cache.getAtLeast('a', 160), same(b));
    expect(cache.getLargestBelow('a', 720), same(a));
    cache.put('b', 500, Uint8List(3));
    expect(cache.getAtLeast('a', 160), isNull);
    expect(cache.bytes, 5);
    expect(cache.get('a', 120), same(a));
  });

  test('一轮只取所需页，快速标记、撤销和恢复均按 ID', () async {
    final repo = _Library(List.generate(150, (i) => photo('$i')));
    final c = OrganizeController(repo: repo);
    await c.init();
    expect(c.total, 16);
    expect(repo.pages, 1);
    final marking = c.markDelete();
    expect(c.seen, 1);
    expect(c.trash.contains('0'), isTrue);
    await marking;
    await c.undo();
    expect(c.trash.count, 0);
    await c.keep();
    await c.favorite();
    await c.flush();
    final saved = await const ProgressStore().load();
    expect(saved!.cursor, 2);
    expect(saved.seenIds, {'0', '1'});
    c.dispose();
    repo.items.insert(0, photo('new'));
    final restored = OrganizeController(repo: repo);
    await restored.init();
    await restored.resume();
    expect(restored.currentItem!.id, '2');
    expect(restored.favThisRound, 1);
    restored.dispose();
  });

  test('回拉取消、快速甩动、手势映射和方向优先级', () {
    const size = Size(360, 460);
    expect(
      resolveSwipe(const Offset(-128, 4), const Offset(380, 0), size),
      isNull,
    );
    expect(
      resolveSwipe(const Offset(-7, 4), const Offset(-920, 0), size),
      isNull,
    );
    expect(
      resolveSwipe(const Offset(-36, 4), const Offset(-720, 0), size),
      SwipeDecision.delete,
    );
    expect(
      resolveSwipe(const Offset(-100, -140), Offset.zero, size),
      SwipeDecision.favorite,
    );
    expect(
      resolveSwipe(
        const Offset(120, 0),
        Offset.zero,
        size,
        rightFavorite: true,
      ),
      SwipeDecision.favorite,
    );
    expect(
      resolveSwipe(
        const Offset(30, -140),
        Offset.zero,
        size,
        rightFavorite: true,
      ),
      SwipeDecision.keep,
    );
  });

  testWidgets('轻点可以打开预览，一次滑动只有一次决策', (tester) async {
    thumbCache.put('0', 2048, makePhoto());
    addTearDown(thumbCache.clear);
    var taps = 0;
    final decisions = <SwipeDecision>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 420,
              child: SwipeCardStack(
                current: photo('0'),
                onTapCard: () => taps++,
                onDecision: decisions.add,
              ),
            ),
          ),
        ),
      ),
    );
    final card = find.byType(SwipeCardStack);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(taps, 1);
    await tester.drag(card, const Offset(170, 0));
    await tester.pumpAndSettle();
    expect(decisions, [SwipeDecision.keep]);
  });

  test('时间条件下推到相册查询，按本地自然日计算', () {
    final cond = MediaRepository.buildFilter(
      SortMode.oldest,
      days: 7,
    ).createTimeCond;
    final now = cond.max;
    expect(cond.min, DateTime(now.year, now.month, now.day - 6));
    expect(
      MediaRepository.buildFilter(SortMode.newest)
          .createTimeCond
          .min
          .millisecondsSinceEpoch,
      0,
    );
  });

  testWidgets('小屏战报可以滚到下一轮', (tester) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var next = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: ReportView(
            total: 16,
            deleted: 2,
            favorites: 4,
            approxMb: 6,
            duration: const Duration(seconds: 20),
            onNextRound: () => next = true,
            onViewTrash: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('再来一轮'));
    await tester.tap(find.text('再来一轮'));
    expect(next, isTrue);
    expect(tester.takeException(), isNull);
  });
}
