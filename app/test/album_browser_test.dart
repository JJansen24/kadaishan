import 'dart:async';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/media_repository.dart';
import 'package:fanpian/data/repositories/progress_store.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/albums/view/album_browser.dart';
import 'package:fanpian/features/albums/view/albums_page.dart';
import 'package:fanpian/features/viewer/media_viewer_page.dart';
import 'package:fanpian/widgets/media_thumb.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'similarity_test.dart' show makePhoto;

MediaItem _media(int i) => MediaItem.fromAsset(
  AssetEntity(
    id: '$i',
    typeInt: i % 7 == 5 ? 2 : 1,
    width: i.isEven ? 600 : 1000,
    height: i.isEven ? 900 : 600,
    createDateSecond: 100,
    modifiedDateSecond: 100,
  ),
);

class _Repo extends MediaRepository {
  final requests = <(String?, MediaFilter, int)>[];
  @override
  Future<List<AlbumItem>> loadAlbums({
    RequestType type = RequestType.common,
  }) async => [
    AlbumItem(
      id: '007',
      name: '旅行',
      count: 10000,
      cover: _media(1),
      lastModified: DateTime(2026),
    ),
  ];
  @override
  Future<({List<MediaItem> items, int total})> browse({
    String? album,
    required MediaFilter filter,
    required int pageIndex,
  }) async {
    requests.add((album, filter, pageIndex));
    final video = filter == MediaFilter.video;
    return (
      items: video
          ? [_media(5)]
          : List.generate(pageSize, (i) => _media(pageSize * pageIndex + i)),
      total: video ? 1 : 10000,
    );
  }

  @override
  Future<List<MediaItem>> favoritesById(List<String> ids) async =>
      ids.map((e) => _media(int.parse(e))).toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('滚动方向改变时在出队前重新选择可见缩略图', () async {
    final gate = Completer<void>();
    final reads = <String>[];
    final cache = ThumbCache(
      loader: (item, _) async {
        reads.add(item.id);
        await gate.future;
        return Uint8List(1);
      },
    );
    int priority = -1;
    final pending = [
      for (var i = 0; i < 4; i++) cache.load(_media(i), 256),
      cache.load(_media(4), 256, priority: () => 1),
      cache.load(_media(5), 256, priority: () => priority),
    ];
    await Future<void>.delayed(Duration.zero);
    priority = 3;
    gate.complete();
    await Future.wait(pending);
    expect(reads.indexOf('5'), lessThan(reads.indexOf('4')));
  });

  Future<void> open(WidgetTester tester, _Repo repo) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: AlbumsPage(
            repository: repo,
            onStartOrganize: (_, _, _) => fail('不应启动整理'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('旅行'));
    await tester.pumpAndSettle();
  }

  final tiles = find.descendant(
    of: find.byType(AlbumBrowser),
    matching: find.byType(MediaThumb),
  );
  testWidgets('轻触只浏览，瀑布流按短列填充，预览不带整理动作', (tester) async {
    const pm = MethodChannel('com.fluttercandies/photo_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pm, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(pm, null));
    final repo = _Repo();
    addTearDown(thumbCache.clear);
    for (final id in [0, 1, repo.pageSize - 1, repo.pageSize]) {
      thumbCache.put('$id', 2048, makePhoto());
    }
    await open(tester, repo);
    expect(repo.requests, [('007', MediaFilter.all, 0)]);
    expect(
      tester.getSize(tiles.at(0)).height,
      greaterThan(tester.getSize(tiles.at(1)).height),
    );
    expect(
      tester.getTopLeft(tiles.at(1)).dx,
      tester.getTopLeft(tiles.at(2)).dx,
    );
    expect(tiles.evaluate().length, lessThan(40));
    await tester.tap(tiles.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final page = tester.widget<MediaViewerPage>(find.byType(MediaViewerPage));
    expect(page.onKeep, isNull);
    expect(page.onDelete, isNull);
    final pager = find.byType(PageView);
    await tester.drag(pager, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 10000'), findsOneWidget);
    tester.widget<PageView>(pager).controller!.jumpToPage(repo.pageSize - 1);
    await tester.pumpAndSettle();
    expect(repo.requests, contains(('007', MediaFilter.all, 1)));
    await tester.drag(pager, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('${repo.pageSize + 1} / 10000'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlbumBrowser), findsOneWidget);
  });

  testWidgets('万项相簿接近末尾时预取下页，快速折返和切换视频后保留位置', (tester) async {
    final repo = _Repo();
    await open(tester, repo);
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(AlbumBrowser),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final first = position();
    first.jumpTo(first.maxScrollExtent - 950);
    await tester.pumpAndSettle();
    expect(repo.requests, contains(('007', MediaFilter.all, 1)));
    final offset = first.pixels;
    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(tiles, findsOneWidget);
    expect(tester.widget<MediaThumb>(tiles).item.isVideo, isTrue);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(position().pixels, closeTo(offset, 1));
    position().jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.widget<MediaThumb>(tiles.first).item.id, '0');
    expect(
      repo.requests.where((r) => r.$3 == 0 && r.$2 == MediaFilter.all),
      hasLength(1),
    );
  });

  testWidgets('选择只更改翻篇收藏，收藏也可筛选，移除最后一项后显示空态', (tester) async {
    final repo = _Repo();
    await open(tester, repo);
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(tiles.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入收藏'));
    await tester.pumpAndSettle();
    expect(await FavoriteStore.load(), ['0']);
    await tester.tap(find.byTooltip('关闭相簿'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    expect(find.text('这个相簿里没有视频'), findsOneWidget);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    await tester.tap(tiles.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏'));
    await tester.pumpAndSettle();
    expect(await FavoriteStore.load(), isEmpty);
    expect(find.text('还没有可查看的收藏'), findsOneWidget);
  });
}
