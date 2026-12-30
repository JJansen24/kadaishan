import 'dart:async';
import 'dart:io';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/user_preferences.dart';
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
import 'package:fanpian/features/organize/widgets/photo_backdrop.dart';
import 'package:fanpian/features/organize/widgets/round_grid.dart';
import 'package:fanpian/features/organize/widgets/swipe_card_stack.dart';
import 'package:fanpian/features/viewer/motion_badge.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';
import 'package:fanpian/features/viewer/media_viewer_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'similarity_test.dart' show makePhoto, makeImage;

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

MediaItem video(String id) => MediaItem.fromStore({
  'id': id,
  'video': true,
  'width': 1920,
  'height': 1080,
  'orientation': 90,
  'title': 'demo.mp4',
  'duration': 3661000,
  'bytes': 5 << 30,
  'created': 1700000000000,
  'modified': 1700000001,
});

class _DirectLibrary extends _Library {
  _DirectLibrary(super.items);

  @override
  Future<List<MediaItem>?> readRound({
    required MediaFilter filter,
    required SortMode sort,
    required int days,
    DateTime? day,
    required int limit,
    required Set<String> excluded,
    required List<String> ids,
    String? album,
  }) async {
    final result = items
        .where(
          (item) =>
              !excluded.contains(item.id) &&
              (ids.isEmpty || ids.contains(item.id)) &&
              (filter == MediaFilter.all ||
                  item.isVideo == (filter == MediaFilter.video)),
        )
        .toList();
    if (sort == SortMode.largest) {
      result.sort((a, b) => (b.sizeBytes ?? 0).compareTo(a.sizeBytes ?? 0));
    }
    return result.take(limit).toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('全库相似扫描能找到第 2000 张之后的重复照片', () async {
    final dir = await Directory.systemTemp.createTemp('full_scan');
    addTearDown(() => dir.delete(recursive: true));
    final items = List.generate(2003, (i) => photo('$i'));
    final index = FingerprintIndex(directory: () async => dir);
    await index.open();
    for (final (i, item) in items.indexed) {
      final n = i == 2002 ? 2002 : i + 1;
      index.put(item, (
        pHash: n * 0x4a5ba361bc4ace9b,
        dHash: n * 0x1238ad7b41c3b91d,
      ));
    }
    final repo = SimilarRepository(repo: _Library(items), index: index);
    addTearDown(repo.dispose);
    final groups = await repo.scan();
    expect(repo.indexed, 2003);
    expect(repo.reused, 2003);
    expect(
      groups.any(
        (g) => g.items.map((m) => m.id).toSet().containsAll(['2001', '2002']),
      ),
      isTrue,
    );
  });

  test('随机换组避开当前队列且不标记已看', () async {
    final repo = _DirectLibrary(List.generate(40, (i) => photo('$i')));
    final controller = OrganizeController(repo: repo);
    await controller.init();
    final first = controller.queueSnapshot.toSet();
    await controller.shuffleRound();
    expect(controller.queueSnapshot.where(first.contains), isEmpty);
    expect(controller.seenCount, 0);
    expect(controller.sort, SortMode.newest);
    controller.dispose();
  });

  testWidgets('相似大图可以左右翻页', (tester) async {
    final items = [photo('8821'), photo('8822')];
    for (final m in items) {
      thumbCache.put(m.id, 2048, makePhoto());
    }
    addTearDown(thumbCache.clear);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: SimilarViewer(items: items, initial: 0),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    for (final dx in [-500.0, 500.0]) {
      await tester.drag(find.byType(PageView), Offset(dx, 0));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(dx < 0 ? '2 / 2' : '1 / 2'), findsOneWidget);
    }
  });

  test('快速滚动跳过过期缩略图，共享请求仍有可见使用者时只解码一次', () async {
    final gate = Completer<void>();
    final reads = <String>[];
    final cache = ThumbCache(
      loader: (item, size) async {
        reads.add(item.id);
        await gate.future;
        return Uint8List.fromList([1]);
      },
    );
    final pending = [
      for (var i = 0; i < 4; i++) cache.load(photo('first$i'), 256),
    ];
    var visible = true;
    pending.add(cache.load(photo('old'), 256, needed: () => visible));
    pending.add(cache.load(photo('both'), 256, needed: () => visible));
    await Future<void>.delayed(Duration.zero);
    visible = false;
    pending.add(cache.load(photo('both'), 256, needed: () => true));
    gate.complete();
    final result = await Future.wait(pending);
    expect(reads, isNot(contains('old')));
    expect(reads.where((id) => id == 'both'), hasLength(1));
    expect(result[4], isNull);
    expect(result[5], same(result[6]));
    expect(await cache.load(photo('old'), 256), isNotNull);
  });

  testWidgets('实况探测只在卡片停稳后触发，旧结果不会污染新卡片', (tester) async {
    const channel = MethodChannel('cn.fanpian/motion');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final reads = <String>[];
    final slow = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final id = call.arguments as String;
      reads.add(id);
      if (id == 'slow') return slow.future;
      return id == 'motion';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> show(String id) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MotionPhotoView(
            item: photo(id),
            child: const SizedBox.expand(),
            builder: (image, badge) => Stack(children: [image, badge]),
          ),
        ),
      ),
    );
    await show('skip');
    await tester.pump(const Duration(milliseconds: 80));
    await show('slow');
    await tester.pump(const Duration(milliseconds: 250));
    await show('still');
    await tester.pump(const Duration(milliseconds: 250));
    slow.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('实况'), findsNothing);
    await show('motion');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('实况'), findsOneWidget);
    expect(reads, ['slow', 'still', 'motion']);
  });

  test('长视频沿用原始字节数、时长与旋转方向', () {
    final clip = video('200');
    expect(clip.asset.type, AssetType.video);
    expect(clip.width, 1080);
    expect(clip.height, 1920);
    expect(mediaDuration(clip.durationMs), '1:01:01');
    expect(mediaDuration(92000), '1:32');
    expect(formatBytes(clip.sizeBytes!), '5.00 GB');
    expect(formatBytes(4700), '5 KB');
  });

  test('混合批量待删、单项保留和连续撤销恢复顺序', () async {
    final repo = _DirectLibrary([
      photo('0'),
      photo('1'),
      video('2'),
      photo('3'),
      photo('4'),
    ]);
    final c = OrganizeController(repo: repo);
    addTearDown(c.dispose);
    await c.init();
    await c.keep();
    await c.decideBatch({'0', '2', '4', '不存在'}, mark: true);
    expect(c.seen, 3);
    expect(c.markedBytes, (5 << 30) + (3 << 20));
    expect(c.trash.count, 2);
    expect(c.currentItem!.id, '1');
    await c.keep();
    expect(c.currentItem!.id, '3');
    await c.undo();
    await c.undo();
    expect(c.seen, 1);
    expect(c.queueSnapshot, repo.items);
    expect(c.seenCount, 1);
    expect(c.trash.count, 0);
    expect(repo.pages, 0);
  });

  test('全选待删或保留均可从结束页撤销，复看跳过待删内容', () async {
    final c = OrganizeController(repo: _Library([photo('0'), video('1')]));
    addTearDown(c.dispose);
    await c.init();
    for (final mark in [true, false]) {
      await c.decideBatch({'0', '1'}, mark: mark);
      expect(c.stage, OrganizeStage.finished);
      expect(c.trash.count, mark ? 2 : 0);
      await c.undo();
      expect(c.stage, OrganizeStage.swiping);
      expect(c.seen, 0);
      expect(c.trash.count, 0);
    }
    await c.keep();
    await c.markDelete();
    await c.nextRound();
    expect(c.stage, OrganizeStage.empty);
    await c.reviewAgain();
    expect(c.total, 1);
    expect(c.currentItem!.id, '0');
  });

  test('切换类型、大文件优先、视频断点恢复和撤销新增收藏', () async {
    final repo = _DirectLibrary([photo('0'), video('1'), video('2')]);
    final c = OrganizeController(repo: repo);
    await c.init();
    await c.configure(16, SortMode.largest, false, 0);
    expect(c.currentItem!.isVideo, isTrue);
    await c.changeFilter(MediaFilter.photo);
    expect(c.total, 1);
    await c.changeFilter(MediaFilter.video);
    expect(c.total, 2);
    await c.favorite();
    await c.flush();
    c.dispose();
    expect(await FavoriteStore.load(), ['1']);
    final restored = OrganizeController(repo: repo);
    addTearDown(restored.dispose);
    await restored.init();
    expect(restored.filter, MediaFilter.video);
    await restored.resume();
    expect(restored.currentItem!.id, '2');
    await restored.undo();
    expect(await FavoriteStore.load(), isEmpty);
    await restored.favorite();
    await restored.keep();
    await restored.nextRound();
    expect(await FavoriteStore.load(), ['1']);
    await restored.reviewAgain();
    await restored.favorite();
    await restored.undo();
    expect(await FavoriteStore.load(), ['1']);
  });

  testWidgets('小屏批量选择只提交勾选的视频', (tester) async {
    tester.view.physicalSize = const Size(320, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final id in ['0', '1']) {
      thumbCache.put(id, 2048, makePhoto());
    }
    addTearDown(thumbCache.clear);
    RoundSelection? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await Navigator.push<RoundSelection>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RoundGrid(items: [photo('0'), video('1')]),
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byType(Hero).first));
    await tester.pump();
    expect(find.textContaining('5.00 GB'), findsOneWidget);
    await tester.tap(find.text('移入待删箱'));
    await tester.pumpAndSettle();
    expect(selected?.ids, {'1'});
    expect(selected?.mark, isTrue);
    expect(tester.takeException(), isNull);
  });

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

  test('冷启动首屏先交付，再继续分页，全程不重复取图', () async {
    final directory = await Directory.systemTemp.createTemp('fp-first-');
    addTearDown(() => directory.delete(recursive: true));
    final repo = _Library(List.generate(73, (i) => photo('$i')));
    final bytes = makePhoto();
    final reads = <String>[];
    final scan = SimilarRepository(
      repo: repo,
      index: FingerprintIndex(directory: () async => directory),
      readSample: (item) async {
        reads.add(item.id);
        return bytes;
      },
    );
    addTearDown(scan.dispose);
    final snapshots = <(int, int)>[];
    final groups = await scan.scan(
      onSnapshot: (_) => snapshots.add((repo.pages, reads.length)),
    );
    expect(snapshots.first, (1, 32));
    expect(reads.length, 73);
    expect(reads.toSet().length, 73);

    expect(scan.reused, 0);
    expect(scan.indexed, 73);
    // 与未启用首屏回调的普通全量扫描对照，包含未成组的尾项。
    final normal = await scan.scan();
    List<List<String>> ids(List<SimilarGroupView> list) => [
      for (final group in list) group.items.map((e) => e.id).toList(),
    ];
    expect(ids(groups), ids(normal));
    expect(scan.reused, 73);
    expect(reads.length, 73);
  });

  test('相似页在整轮结束前保存第一批指纹并返回预览', () async {
    final directory = await Directory.systemTemp.createTemp('fp-resume-');
    addTearDown(() => directory.delete(recursive: true));
    final items = List.generate(40, (i) => photo('$i'));
    final bytes = makePhoto();
    final repo = _Library(items);
    final previews = <SimilarGroupView>[];
    final scan = SimilarRepository(
      repo: repo,
      index: FingerprintIndex(directory: () async => directory),
      readSample: (_) async => bytes,
    );
    await scan.scan(
      onSnapshot: (groups) {
        previews.addAll(groups);
        scan.cancel();
      },
    );
    expect(previews, isNotEmpty);
    final warm = SimilarRepository(
      repo: repo,
      index: FingerprintIndex(directory: () async => directory),
      readSample: (_) async => bytes,
    );
    await warm.scan();
    expect(warm.reused, 32);
    expect(warm.indexed, 40);
    scan.dispose();
    warm.dispose();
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

  testWidgets('下拉相簿渐显，悬停不打开，移出取消，松手才打开更多', (tester) async {
    thumbCache.put('0', 2048, makePhoto());
    addTearDown(thumbCache.clear);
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
                onDecision: (_) => fail('未选择相簿'),
              ),
            ),
          ),
        ),
      ),
    );
    const pm = MethodChannel('com.fluttercandies/photo_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pm, (call) async => {'data': []});
    addTearDown(() => messenger.setMockMethodCallHandler(pm, null));
    final center = tester.getCenter(find.byType(SwipeCardStack));
    final touch = await tester.startGesture(center);
    await touch.moveBy(const Offset(0, 65));
    await tester.pump();
    final fade = find.ancestor(
      of: find.text('更多'),
      matching: find.byType(Opacity),
    );
    expect(
      tester.widget<Opacity>(fade.first).opacity,
      allOf(greaterThan(0), lessThan(1)),
    );
    final right = center + const Offset(125, 170);
    await touch.moveTo(right);
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.text('添加到相簿'), findsNothing);
    await touch.moveTo(center);
    await touch.up();
    await tester.pumpAndSettle();
    expect(find.text('更多'), findsNothing);
    expect(find.text('添加到相簿'), findsNothing);
    final next = await tester.startGesture(center);
    await next.moveTo(right);
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.text('添加到相簿'), findsNothing);
    await next.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('添加到相簿'), findsOneWidget);
    expect(find.text('暂无可添加的其他相簿'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('添加到相簿'), findsNothing);
  });

  testWidgets('照片详情按实际 EXIF 展示拍摄参数，缺失的项目不占位', (tester) async {
    const channel = MethodChannel('cn.fanpian/round');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'details'
          ? {
              'FNumber': 1.8,
              'FocalLength': 26.0,
              'ExposureTime': 0.008,
              'ISOSpeedRatings': 0,
            }
          : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(body: Center(child: MediaInfo(photo('81')))),
      ),
    );
    await tester.tap(find.byType(MediaInfo));
    await tester.pumpAndSettle();
    for (final value in ['ƒ/1.8', '26 mm', '1/125 s']) {
      expect(find.text(value), findsOneWidget);
    }
    expect(find.text('感光度'), findsNothing);
  });

  testWidgets('视频角标打开详情并暂停，使用原视频的尺寸和时长', (tester) async {
    const channel = MethodChannel('cn.fanpian/round');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'width': 3840,
        'height': 2160,
        'duration': 6000,
        'title': 'sample.mov',
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    var paused = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: Center(
            child: MediaInfo(video('1'), beforeOpen: () => paused = true),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(MediaInfo));
    await tester.pumpAndSettle();
    expect(paused, isTrue);
    for (final value in [
      '4K',
      '3840 × 2160',
      '0:06',
      'MOV',
      'sample.mov',
      '5.00 GB',
    ]) {
      expect(find.text(value), findsWidgets);
    }
  });

  testWidgets('滑动提示在照片让出的空间显示图标，回拉取消时消失', (tester) async {
    thumbCache.put('0', 2048, makePhoto());
    addTearDown(thumbCache.clear);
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
                onDecision: (_) => fail('已回拉'),
              ),
            ),
          ),
        ),
      ),
    );
    final card = find.byType(SwipeCardStack);
    final center = tester.getCenter(card);
    for (final (delta, icon) in [
      (const Offset(-95, 0), Icons.delete_rounded),
      (const Offset(95, 0), Icons.check_rounded),
      (const Offset(0, -95), Icons.favorite_rounded),
    ]) {
      final touch = await tester.startGesture(center);
      await touch.moveBy(delta * .25);
      await tester.pump();
      await touch.moveBy(delta * .75);
      await tester.pump();
      expect(find.byType(Chip), findsNothing);
      final point = tester.getCenter(find.byIcon(icon));
      expect(
        (point - center).dx * delta.dx + (point - center).dy * delta.dy,
        lessThan(0),
      );
      await touch.moveBy(-delta * .75);
      await touch.cancel();
      await tester.pumpAndSettle();
      expect(find.byIcon(icon), findsNothing);
    }
  });

  testWidgets('相簿回弹可被打断，同一次下拉转向仍显示提示并只提交一次', (tester) async {
    thumbCache.put('0', 2048, makePhoto());
    addTearDown(thumbCache.clear);
    const pm = MethodChannel('com.fluttercandies/photo_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pm, (_) async => {'data': []});
    addTearDown(() => messenger.setMockMethodCallHandler(pm, null));
    final decisions = <SwipeDecision>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 420,
              child: SwipeCardStack(
                current: photo('0'),
                onDecision: decisions.add,
              ),
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(SwipeCardStack));
    final first = await tester.startGesture(center);
    await first.moveBy(const Offset(0, 90));
    await tester.pump();
    await first.up();
    await tester.pump(const Duration(milliseconds: 30));
    final touch = await tester.startGesture(center);
    for (final (delta, icon) in [
      (const Offset(100, 20), Icons.check_rounded),
      (const Offset(0, -110), Icons.favorite_rounded),
      (const Offset(-110, 40), Icons.delete_rounded),
    ]) {
      await touch.moveTo(center + const Offset(0, 115));
      await tester.pump();
      expect(find.text('更多'), findsOneWidget);
      await touch.moveTo(center + delta);
      await tester.pump();
      expect(find.text('更多'), findsNothing);
      expect(find.byIcon(icon), findsOneWidget);
      expect(decisions, isEmpty);
    }
    await touch.up();
    await tester.pumpAndSettle();
    expect(decisions, [SwipeDecision.delete]);
  });

  testWidgets('横拖与手指等距，下一张按自身比例原位显现，停留和跨方向回拉不提交', (t) async {
    for (final id in ['0', '1']) {
      thumbCache.put(id, 2048, makePhoto());
    }
    addTearDown(thumbCache.clear);
    final decisions = <SwipeDecision>[];
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 420,
              child: SwipeCardStack(
                current: photo('0'),
                next1: video('1'),
                onDecision: decisions.add,
              ),
            ),
          ),
        ),
      ),
    );
    final center = t.getCenter(find.byType(SwipeCardStack));
    final next = find.byKey(const ValueKey('nextCard'));
    final light = find.byKey(const ValueKey('swipeLight'));
    double opacity() => t.widget<Opacity>(next).opacity;
    LinearGradient gradient() =>
        ((t.widget<DecoratedBox>(light).decoration as BoxDecoration).gradient!
            as LinearGradient);
    expect(opacity(), 0);
    expect(find.byType(MediaInfo), findsOneWidget);
    expect(find.byType(MotionPhotoView), findsOneWidget);
    expect(find.byType(Hero), findsOneWidget);
    expect(t.getSize(next).aspectRatio, closeTo(9 / 16, .001));
    final touch = await t.startGesture(center);
    for (final dx in [12.0, 60.0, 150.0, 60.0, -90.0]) {
      await touch.moveTo(center + Offset(dx, 0));
      await t.pump();
      final pivot = center + const Offset(0, 300 * 2.45);
      expect(t.getCenter(light).dx, closeTo(center.dx + dx, .01));
      expect((t.getCenter(light) - pivot).distance, closeTo(300 * 2.45, .01));
      expect(t.getCenter(light).dy, greaterThan(center.dy));
      final top = t.getTopRight(light) - t.getTopLeft(light);
      expect(top.dy.sign, dx.sign);
      expect(top.distance, closeTo(300, .01));
      expect((t.getCenter(next) - center).distance, lessThan(.01));
      expect(opacity(), closeTo(dx.abs() / 300, .001));
      final grad = gradient();
      expect(grad.begin, dx < 0 ? Alignment.centerLeft : Alignment.centerRight);
      expect(grad.colors.last.a, 0);
      final color = grad.colors.first;
      expect(color.g > color.r, dx > 0);
      expect(find.byKey(const ValueKey('swipeHint')), findsNothing);
      await t.pump(const Duration(milliseconds: 500));
      expect(opacity(), closeTo(dx.abs() / 300, .001));
      expect(decisions, isEmpty);
    }
    await touch.moveTo(center);
    await touch.up();
    await t.pumpAndSettle();
    expect(opacity(), 0);
    expect(light, findsNothing);
    expect(decisions, isEmpty);
  });

  testWidgets('深色模式从当前缩略图到下一张平滑取色，两端保持透明', (t) async {
    final progress = ValueNotifier<(String?, double)>(('red', 0));
    addTearDown(progress.dispose);
    addTearDown(thumbCache.clear);
    thumbCache.put('red', 2048, makeImage(w: 48, h: 48, r: 255, g: 0, b: 0));
    thumbCache.put('blue', 2048, makeImage(w: 48, h: 48, r: 0, g: 0, b: 255));
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: PhotoBackdrop(
            current: photo('red'),
            next: photo('blue'),
            progress: progress,
          ),
        ),
      ),
    );
    final backdrop = find.descendant(
      of: find.byType(PhotoBackdrop),
      matching: find.byType(DecoratedBox),
    );
    List<Color> bands() {
      final box = t.widget<DecoratedBox>(backdrop).decoration as BoxDecoration;
      return (box.gradient! as LinearGradient).colors;
    }

    // 图片解码与小图回读通过引擎线程完成。
    progress.value = ('red', 1);
    for (var n = 0; n < 100; n++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 80));
      if (backdrop.evaluate().isNotEmpty && bands()[1].b > .9) break;
    }
    await t.pumpAndSettle();
    expect(bands()[1].b, greaterThan(.9));
    expect(bands()[1].a, lessThan(.16));
    expect(bands().first.a, 0);
    expect(bands().last.a, 0);
    progress.value = ('red', .5);
    await t.pump();
    expect(bands()[1].r, closeTo(.5, .02));
    expect(bands()[1].b, closeTo(.5, .02));
    progress.value = ('red', 0);
    await t.pump();
    expect(bands()[1].r, greaterThan(.9));
  });

  testWidgets('收向待删箱，连续撤销分别从右侧和待删箱回到中心', (t) async {
    for (final id in ['a', 'b', 'c']) {
      thumbCache.put(id, 2048, makePhoto());
    }
    addTearDown(thumbCache.clear);
    final key = GlobalKey<SwipeCardStackState>();
    final decisions = <SwipeDecision>[];
    const bin = Offset(518, 42);
    final items = [photo('a'), photo('b'), photo('c')];
    Future<void> show(int i) => t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 420,
              child: SwipeCardStack(
                key: key,
                trashCenter: () => bin,
                index: i,
                current: items[i],
                next1: i < 2 ? items[i + 1] : null,
                onDecision: decisions.add,
              ),
            ),
          ),
        ),
      ),
    );
    await show(0);
    final front = find.byType(MotionPhotoView);
    final center = t.getCenter(front);
    final finger = await t.startGesture(center);
    await finger.moveBy(const Offset(-90, 0));
    await t.pump();
    expect(t.getCenter(front).dx, closeTo(center.dx - 90, .1));
    await finger.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 130));
    expect(t.getCenter(front).dy, lessThan(center.dy));
    expect(
      t.renderObject(front).getTransformTo(null).entry(0, 0),
      lessThan(.85),
    );
    await t.pumpAndSettle();
    await show(1);
    key.currentState!.trigger(SwipeDecision.keep);
    await t.pumpAndSettle();
    await show(2);
    await show(1);
    await t.pump(const Duration(milliseconds: 36));
    expect(t.getCenter(front).dx, greaterThan(center.dx));
    await t.pumpAndSettle();
    await show(0);
    await t.pump(const Duration(milliseconds: 16));
    expect((t.getCenter(front) - bin).distance, lessThan(40));
    await t.pumpAndSettle();
    expect(t.getCenter(front), center);
    expect(decisions, [SwipeDecision.delete, SwipeDecision.keep]);
  });

  testWidgets('截住回弹继续拖不跳位，撤销和上滑复用底图，减弱动态时不旋转', (t) async {
    for (final id in ['a', 'b']) {
      thumbCache.put(id, 2048, makePhoto());
    }
    addTearDown(thumbCache.clear);
    final decisions = <SwipeDecision>[];
    Future<void> show(int index, {bool reduced = false}) => t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Center(
              child: SizedBox(
                width: 300,
                height: 420,
                child: SwipeCardStack(
                  current: index == 1 ? video('b') : photo('a'),
                  next1: index == 1 ? null : video('b'),
                  index: index,
                  onDecision: decisions.add,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await show(1);
    await show(0);
    final card = find.byType(MotionPhotoView);
    final next = find.byKey(const ValueKey('nextCard'));
    double opacity() => t.widget<Opacity>(next).opacity;
    expect(opacity(), 1);
    await t.pump(const Duration(milliseconds: 65));
    expect(opacity(), inExclusiveRange(0, 1));
    await t.pumpAndSettle();
    expect(opacity(), 0);
    final center = t.getCenter(card);
    final drag = await t.startGesture(center);
    await drag.moveBy(const Offset(52, 0));
    await t.pump();
    await drag.cancel();
    await t.pump();
    await t.pump(const Duration(milliseconds: 32));
    final before = t.getCenter(card);
    expect(before.dx, inExclusiveRange(center.dx, center.dx + 52));
    final again = await t.startGesture(center);
    await t.pump();
    expect((t.getCenter(card) - before).distance, lessThan(.01));
    await again.moveBy(const Offset(24, 0));
    await t.pump();
    expect(t.getCenter(card).dx, closeTo(before.dx + 24, .01));
    await again.cancel();
    await t.pumpAndSettle();
    await show(0, reduced: true);
    final up = await t.startGesture(center);
    await up.moveBy(const Offset(-90, 0));
    await t.pump();
    expect(t.getTopLeft(card).dy, t.getTopRight(card).dy);
    await up.moveTo(center - const Offset(0, 210));
    await t.pump();
    expect(opacity(), closeTo(.5, .001));
    await up.cancel();
    await t.pumpAndSettle();
    expect(decisions, isEmpty);
    expect(opacity(), 0);
  });

  testWidgets('异步提交时只显示下一张，换卡后底图重置，关闭提示仍能看到后图', (t) async {
    for (final id in ['0', '1', '2']) {
      thumbCache.put(id, 2048, makePhoto());
    }
    addTearDown(thumbCache.clear);
    SharedPreferences.setMockInitialValues({'option.swipeHints': false});
    final prefs = UserPreferences(await SharedPreferences.getInstance());
    addTearDown(prefs.dispose);
    final wait = Completer<void>();
    final decisions = <SwipeDecision>[];
    int i = 0;
    await t.pumpWidget(
      PreferenceScope(
        notifier: prefs,
        child: MaterialApp(
          theme: AppTheme.build(AppColors.dark),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                height: 420,
                child: StatefulBuilder(
                  builder: (_, update) => SwipeCardStack(
                    current: photo('$i'),
                    next1: photo('${i + 1}'),
                    rightFavorite: true,
                    onDecision: (decision) async {
                      decisions.add(decision);
                      await wait.future;
                      update(() => i++);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final stack = find.byType(SwipeCardStack);
    final next = find.byKey(const ValueKey('nextCard'));
    final center = t.getCenter(stack);
    final touch = await t.startGesture(center);
    await touch.moveBy(const Offset(155, 0));
    await t.pump();
    expect(t.widget<Opacity>(next).opacity, greaterThan(.5));
    expect(find.byKey(const ValueKey('swipeLight')), findsNothing);
    await touch.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 65));
    expect(t.widget<Opacity>(next).opacity, greaterThan(.52));
    await t.pumpAndSettle();
    expect(decisions, [SwipeDecision.favorite]);
    expect(t.widget<Opacity>(next).opacity, 1);
    expect(t.getCenter(find.byType(MotionPhotoView)).dx, greaterThan(800));
    await t.drag(stack, const Offset(-150, 0));
    await t.pumpAndSettle();
    expect(decisions, hasLength(1));
    wait.complete();
    await t.pumpAndSettle();
    // 新前景卡会延迟探测实况，探测结束后仍应保持居中。
    await t.pump(const Duration(milliseconds: 200));
    expect(t.widget<MediaInfo>(find.byType(MediaInfo)).item.id, '1');
    expect(t.widget<Opacity>(next).opacity, 0);
    expect(t.getCenter(find.byType(MotionPhotoView)), center);
  });

  testWidgets('轻点只预览，划卡达标松手即振一次，动画结束再提交', (tester) async {
    const channel = MethodChannel('cn.fanpian/haptics');
    final messenger = tester.binding.defaultBinaryMessenger;
    final haptics = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      haptics.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
    await tester.drag(card, const Offset(24, 0));
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 90)),
    );
    await tester.drag(card, const Offset(170, 0));
    expect(haptics, ['confirm']);
    expect(decisions, isEmpty);
    await tester.pumpAndSettle();
    expect(haptics, ['confirm']);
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
