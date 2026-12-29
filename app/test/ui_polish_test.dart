import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as video;
import 'package:fanpian/data/repositories/trash_bin.dart';
import 'package:fanpian/widgets/preview_anchor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:fanpian/core/user_preferences.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/services/media_permission_service.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/albums/view/album_layout.dart';
import 'package:fanpian/features/organize/widgets/date_picker_sheet.dart';
import 'package:fanpian/features/organize/widgets/empty_states.dart';
import 'package:fanpian/features/viewer/media_viewer_page.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';
import 'package:fanpian/features/viewer/video_viewer_page.dart';
import 'package:fanpian/widgets/app_ui.dart';
import 'package:fanpian/widgets/media_thumb.dart';

Uint8List _sampleJpg() =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 8)));

MediaItem _item(String id, {String title = 'IMG_3119.JPG'}) {
  final created = DateTime(2019, 11, 22, 22, 43);
  final asset = AssetEntity(
    id: id,
    typeInt: AssetType.image.index,
    width: 1440,
    height: 1080,
    duration: 0,
    orientation: 0,
    createDateSecond: created.millisecondsSinceEpoch ~/ 1000,
    modifiedDateSecond: created.millisecondsSinceEpoch ~/ 1000,
    title: title,
  );
  return MediaItem(
    id: id,
    asset: asset,
    createdAt: created,
    isVideo: false,
    width: 1440,
    height: 1080,
    durationMs: 0,
    title: title,
    sizeBytes: 215 * 1024,
  );
}

Widget _wrap(Widget child) =>
    MaterialApp(theme: AppTheme.build(AppColors.light), home: child);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const roundChannel = MethodChannel('cn.fanpian/round');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(roundChannel, (call) async {
          if (call.method == 'details') {
            return <String, Object?>{
              'title': 'IMG_3119.JPG',
              'bytes': 215 * 1024,
              'mime': 'image/jpeg',
            };
          }
          return null;
        });
  });

  tearDown(() {
    thumbCache.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(roundChannel, null);
  });

  testWidgets('Android 侧滑返回中保持整页原位，取消不退出，确认才关闭', (tester) async {
    await tester.pumpWidget(_wrap(const Scaffold(body: Text('首页'))));
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    final route = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('预览')),
    );
    nav.push(route);
    await tester.pumpAndSettle();
    Future<void> back(String method, double progress) async {
      const channel = SystemChannels.backGesture;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall(method, {
            'progress': progress,
            'swipeEdge': 1,
            'touchOffset': [760.0, 300.0],
          }),
        ),
        null,
      );
      await tester.pump();
    }

    for (final commit in [false, true]) {
      await back('startBackGesture', 0);
      await back('updateBackGestureProgress', .7);
      expect(route.animation!.value, 1);
      expect(nav.userGestureInProgress, isFalse);
      await back(commit ? 'commitBackGesture' : 'cancelBackGesture', 0);
      await tester.pumpAndSettle();
      expect(find.text('预览'), commit ? findsNothing : findsOneWidget);
    }
  });

  test('切换强调色后深色背景保持纯黑，弹层与卡片使用中性灰', () {
    final colors = AppColors.dark.copyWithAccent(Colors.orange);
    final theme = AppTheme.build(colors);
    expect(theme.scaffoldBackgroundColor, Colors.black);
    expect(colors.sheet.r, greaterThan(colors.paper2.r));
    expect(colors.popover.r, greaterThan(colors.sheet.r));
    expect(colors.raised.r, greaterThan(colors.popover.r));
    expect(theme.dialogTheme.backgroundColor, colors.popover);
    expect(theme.bottomSheetTheme.modalBackgroundColor, colors.sheet);
    for (final c in [
      colors.glass,
      colors.glass2,
      colors.sheet,
      colors.popover,
      colors.raised,
      theme.colorScheme.surfaceContainerHigh,
    ]) {
      expect(c.r, c.g);
      expect(c.g, c.b);
    }
  });

  testWidgets('高清图在翻页停稳后渐入，解码前保留底图，完成后释放底图', (t) async {
    SharedPreferences.setMockInitialValues({});
    final item = _item('detail');
    final low = _sampleJpg(), high = _sampleJpg();
    thumbCache.put(item.id, 720, low);
    Future<void> show(bool paging, double dpr) => t.pumpWidget(
      _wrap(
        MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 720),
            devicePixelRatio: dpr,
          ),
          child: MediaViewerPage(item: item, paging: paging),
        ),
      ),
    );
    Finder picture(Uint8List bytes) => find.byWidgetPredicate(
      (w) => w is Image && w.image == MemoryImage(bytes),
    );
    await show(true, 2);
    expect(picture(low), findsOneWidget);
    await t.runAsync(() async {
      await precacheImage(MemoryImage(high), t.element(picture(low)));
    });
    thumbCache.put(item.id, 1080, high);
    await show(true, 3);
    expect(picture(low), findsOneWidget);
    expect(picture(high), findsNothing);
    await show(false, 3);
    await t.pump(const Duration(milliseconds: 60));
    expect(picture(low), findsOneWidget);
    expect(picture(high), findsOneWidget);
    await t.pumpAndSettle();
    expect(picture(low), findsNothing);
    expect(picture(high), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('预览的实况标识和文件大小陆续到达时，右上角日期与胶囊保持原位', (tester) async {
    const motion = MethodChannel('cn.fanpian/motion');
    final result = Completer<bool>();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      motion,
      (call) async => call.method == 'probe' ? result.future : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(motion, null));
    final asset = _item('live-tag').asset;
    thumbCache.put(asset.id, 2048, _sampleJpg());
    Future<void> show(int? bytes) async {
      await tester.pumpWidget(
        _wrap(
          MediaViewerPage(item: MediaItem.fromAsset(asset, sizeBytes: bytes)),
        ),
      );
      await tester.pump();
    }

    await show(null);
    final tag = find.byType(MediaInfo);
    final initial = tester.getRect(tag);
    final text = find.descendant(of: tag, matching: find.byType(Text)).first;
    final age = tester.getTopLeft(text);
    result.complete(true);
    await tester.pump();
    await tester.pump();
    expect(find.text('实况'), findsOneWidget);
    expect(tester.getRect(tag), initial);
    await show(123 << 20);
    expect(tester.getRect(tag), initial);
    expect(tester.getTopLeft(text), age);
    expect(find.text('123.0 MB'), findsOneWidget);
  });

  testWidgets('预览页日期标签支持单击显隐、双击放大自动隐藏及底部元信息弹窗', (tester) async {
    final item = _item('101');
    thumbCache.put(item.id, 2048, _sampleJpg());
    await tester.pumpWidget(_wrap(MediaViewerPage(item: item)));
    await tester.pump(const Duration(milliseconds: 300));

    AnimatedOpacity infoOpacity() => tester.widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byType(MediaInfo),
        matching: find.byType(AnimatedOpacity),
      ),
    );

    // 默认无缩放状态下展示，且右侧带有小箭头
    expect(infoOpacity().opacity, 1.0);
    expect(find.byType(AppChevron), findsOneWidget);

    // 点击日期胶囊，从底部弹出元信息卡片
    await tester.tap(find.byType(MediaInfo));
    await tester.pumpAndSettle();
    expect(find.text('无位置信息'), findsOneWidget);
    expect(find.text('1440 × 1080 · 2 MP'), findsOneWidget);
    expect(find.text('JPG'), findsOneWidget);
    expect(find.text('IMG_3119.JPG'), findsOneWidget);

    // 关闭弹窗
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    // 无缩放下单击隐藏，再单击恢复展示
    final center = tester.getCenter(find.byType(InteractiveViewer));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(infoOpacity().opacity, 0.0);

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(infoOpacity().opacity, 1.0);

    // 双击放大后自动隐藏
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(infoOpacity().opacity, 0.0);

    // 放大状态下单击不会把标签切出
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(infoOpacity().opacity, 0.0);

    // 再次双击还原后自动恢复展示
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(infoOpacity().opacity, 1.0);
  });

  test('相簿翻页保留可见项位置，跨屏跳转时露出目标缩略图', () {
    final layout = AlbumLayout()
      ..update(List.generate(60, (i) => _item('album-$i')), 409);
    // 两列宽 200，4:3 的照片高度 150，行间距 9。
    expect(layout.revealOffset(4, 0, 500), isNull);
    expect(layout.revealOffset(40, 0, 500), 20 * 159 + 150 - 500);
    expect(layout.revealOffset(2, 1800, 500), 159);
    expect(layout.revealOffset(60, 0, 500), isNull);
  });

  testWidgets('翻页后下拉收回当前列表底部的缩略图，取消或结束后恢复原图', (tester) async {
    final items = [_item('one'), _item('two')];
    for (final item in items) {
      thumbCache.put(item.id, 2048, _sampleJpg());
    }
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: Stack(
            children: [
              for (var i = 0; i < 2; i++)
                Positioned(
                  left: 30 + i * 600,
                  top: 450,
                  width: 110,
                  height: 100,
                  child: MediaThumb(
                    item: items[i],
                    size: 2048,
                    heroTag: 'grid-${items[i].id}',
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final target = tester.getCenter(find.byType(MediaThumb).last);
    PreviewRoute.show(
      tester.element(find.byType(MediaThumb).first),
      (_) => MediaPager(items: items, initial: 0, heroPrefix: 'grid'),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-620, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    final image = find.descendant(
      of: find.byType(MediaViewerPage),
      matching: find.byType(Image),
    );
    final origin = tester.getCenter(image);
    final cancel = await tester.startGesture(origin);
    await cancel.moveBy(const Offset(0, 50));
    await tester.pump();
    expect(PreviewAnchor.find('grid-two')!.opacity, 0);
    expect(PreviewAnchor.find('grid-one')!.opacity, 1);
    await cancel.cancel();
    await tester.pumpAndSettle();
    expect(PreviewAnchor.find('grid-two')!.opacity, 1);
    final drag = await tester.startGesture(origin);
    await drag.moveBy(const Offset(0, 140));
    await tester.pump();
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 195));
    expect((tester.getCenter(image) - target).distance, lessThan(20));
    await tester.pumpAndSettle();
    expect(find.byType(MediaPager), findsNothing);
    expect(PreviewAnchor.find('grid-two')!.opacity, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(PreviewAnchor.find('grid-two'), isNull);
  });

  testWidgets('预览待删跳过已标记项，撤销回到原图，最后一项完成后回列表', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final trash = TrashBin();
    await trash.load();
    await trash.add('two', sizeBytes: 32);
    final items = [_item('one'), _item('two'), _item('three')];
    for (final item in items) {
      thumbCache.put(item.id, 2048, _sampleJpg());
    }
    await tester.pumpWidget(
      PreviewLibrary(
        trash: trash,
        changed: () {},
        child: _wrap(const Scaffold(body: Text('原列表'))),
      ),
    );
    PreviewRoute.show(
      tester.element(find.text('原列表')),
      (_) => MediaPager(items: items, initial: 0, heroPrefix: 'pending'),
    );
    await tester.pumpAndSettle();
    Future<void> mark() async {
      await tester.tap(find.byTooltip('移入待删箱'));
      await tester.pumpAndSettle();
    }

    await mark();
    expect(trash.contains('one'), isTrue);
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(trash.contains('one'), isFalse);
    expect(find.text('1 / 3'), findsOneWidget);
    await mark();
    await mark();
    expect(find.byType(MediaPager), findsNothing);
    expect(trash.count, 3);
  });

  testWidgets('大图下拉跟手，短拉或取消回弹，松手后才退出', (tester) async {
    final item = _item('321');
    thumbCache.put(item.id, 2048, _sampleJpg());
    await tester.pumpWidget(_wrap(const Scaffold(body: Text('首页'))));
    openMediaViewer(tester.element(find.text('首页')), item);
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(InteractiveViewer));
    final image = find.byType(Image);
    final origin = tester.getCenter(image);
    double displayedWidth() =>
        tester.getTopRight(image).dx - tester.getTopLeft(image).dx;
    final width = displayedWidth();
    final drag = await tester.startGesture(center);
    await drag.moveBy(const Offset(0, 60));
    await tester.pump();
    final halfway = displayedWidth();
    expect(halfway, lessThan(width));
    await drag.moveBy(const Offset(0, 90));
    await tester.pump();
    expect(displayedWidth(), lessThan(halfway));
    expect(tester.getCenter(image).dy, greaterThan(origin.dy + 90));
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(displayedWidth(), closeTo(width, .01));
    expect(tester.getCenter(image), origin);
    await tester.dragFrom(center, const Offset(0, 32));
    await tester.pumpAndSettle();
    expect(tester.getCenter(image), origin);
    final retract = await tester.startGesture(center);
    await retract.moveBy(const Offset(0, 150));
    await tester.pump();
    await retract.moveBy(const Offset(0, -140));
    await retract.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(image), origin);

    Future<void> doubleTapThenPull() async {
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      await tester.dragFrom(center, const Offset(0, 160));
      await tester.pumpAndSettle();
    }

    await doubleTapThenPull(); // 放大后只能平移。
    expect(find.byType(MediaViewerPage), findsOneWidget);
    await doubleTapThenPull(); // 还原后才允许退出。
    expect(find.byType(MediaViewerPage), findsNothing);
    expect(find.text('首页'), findsOneWidget);
  });

  testWidgets('相似照片预览采用左右滑动切换', (tester) async {
    final items = [_item('1', title: 'A.JPG'), _item('2', title: 'B.JPG')];
    for (final item in items) {
      thumbCache.put(item.id, 2048, _sampleJpg());
    }
    await tester.pumpWidget(_wrap(SimilarViewer(items: items, initial: 0)));
    await tester.pump(const Duration(milliseconds: 300));

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.scrollDirection, Axis.horizontal);
    expect(find.text('1 / 2'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
  });

  testWidgets('自定义日期选择面板支持快捷日期、年月切换与确认返回', (tester) async {
    DatePickResult? picked;
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  picked = await showOrganizeDateSheet(context);
                },
                child: const Text('打开日期'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开日期'));
    await tester.pumpAndSettle();

    expect(find.text('按日期整理'), findsOneWidget);
    expect(find.text('昨天'), findsOneWidget);

    await tester.tap(find.text('昨天'));
    await tester.pumpAndSettle();

    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    await tester.tap(find.text('确认 ${yesterday.month} 月 ${yesterday.day} 日'));
    await tester.pumpAndSettle();

    expect(picked?.date?.year, yesterday.year);
    expect(picked?.date?.month, yesterday.month);
    expect(picked?.date?.day, yesterday.day);
  });

  testWidgets('统一悬浮下拉菜单、胶囊开关、筛选标签与确认弹窗交互完整', (tester) async {
    String selected = 'newest';
    bool enabled = false;
    bool? confirmed;

    await tester.pumpWidget(
      _wrap(
        StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: [
                AppPillDropdown<String>(
                  tooltip: '测试下拉',
                  label: selected == 'newest' ? '最新优先' : '最早优先',
                  onSelected: (v) => setState(() => selected = v),
                  options: [
                    AppMenuOption(
                      value: 'newest',
                      label: '最新优先',
                      selected: selected == 'newest',
                    ),
                    AppMenuOption(
                      value: 'oldest',
                      label: '最早优先',
                      selected: selected == 'oldest',
                    ),
                  ],
                ),
                AppSwitch(
                  value: enabled,
                  onChanged: (v) => setState(() => enabled = v),
                ),
                AppPillChip(
                  label: '2026',
                  selected: enabled,
                  onTap: () => setState(() => enabled = !enabled),
                ),
                TextButton(
                  onPressed: () async {
                    confirmed = await showAppConfirmDialog(
                      context: context,
                      title: '确认操作？',
                      message: '这是一个统一风格的弹窗',
                      icon: Icons.auto_awesome_rounded,
                      confirmLabel: '确认执行',
                    );
                  },
                  child: const Text('打开弹窗'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('测试下拉'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最早优先'));
    await tester.pumpAndSettle();
    expect(selected, 'oldest');

    await tester.tap(find.byType(AppSwitch));
    await tester.pumpAndSettle();
    expect(enabled, isTrue);

    await tester.tap(find.text('打开弹窗'));
    await tester.pumpAndSettle();
    expect(find.text('确认操作？'), findsOneWidget);
    await tester.tap(find.text('确认执行'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });

  testWidgets('视频进度条横拖与斜拖不误切分页，松手后画面区域正常翻页', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var currentPage = 0;
    var locked = false;
    var posMs = 10000.0;
    var scrubbing = false;
    double? lastEndedMs;
    double? lastTappedMs;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            backgroundColor: Colors.black,
            body: PageView(
              physics: locked ? const NeverScrollableScrollPhysics() : null,
              onPageChanged: (i) => setState(() => currentPage = i),
              children: [
                Column(
                  children: [
                    const Expanded(
                      child: Center(
                        child: Text(
                          '视频页面',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                    Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => setState(() => locked = true),
                      onPointerUp: (_) => setState(() => locked = false),
                      onPointerCancel: (_) => setState(() => locked = false),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: VideoScrubBar(
                          positionMs: posMs,
                          durationMs: 60000,
                          bufferedMs: 36000,
                          activeColor: AppColors.dark.accent,
                          scrubbing: scrubbing,
                          onScrubStart: (v) => setState(() {
                            scrubbing = true;
                            posMs = v;
                          }),
                          onScrubUpdate: (v) => setState(() => posMs = v),
                          onScrubEnd: (v) => setState(() {
                            scrubbing = false;
                            posMs = v;
                            lastEndedMs = v;
                          }),
                          onTapSeek: (v) => setState(() {
                            posMs = v;
                            lastTappedMs = v;
                          }),
                        ),
                      ),
                    ),
                    const SizedBox(height: 60),
                  ],
                ),
                const Center(
                  child: Text('下一页', style: TextStyle(color: Colors.white)),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final bar = find.byType(VideoScrubBar);
    final rect = tester.getRect(bar);

    // 1) 从右往左猛拖进度条（平时最容易误切到下一页的手势）：必须留在第 0 页且精准回退进度
    await tester.timedDragFrom(
      Offset(rect.left + rect.width * 0.80, rect.center.dy),
      const Offset(-210, 0),
      const Duration(milliseconds: 220),
    );
    await tester.pumpAndSettle();
    expect(currentPage, 0);
    expect(lastEndedMs, isNotNull);
    expect(lastEndedMs!, lessThan(18000));

    // 2) 斜向手抖从左往右拖进度条（带垂直偏移 +28px）：依然稳稳拉动进度且不翻页
    await tester.timedDragFrom(
      Offset(rect.left + rect.width * 0.20, rect.center.dy - 14),
      const Offset(200, 28),
      const Duration(milliseconds: 240),
    );
    await tester.pumpAndSettle();
    expect(currentPage, 0);
    expect(lastEndedMs!, greaterThan(40000));

    // 3) 单击进度条正中央直达约 50% 位置（30s）
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    expect(currentPage, 0);
    expect(lastTappedMs, isNotNull);
    expect(lastTappedMs!, closeTo(30000, 1500));

    // 4) 松手后在视频画面空白处向左划，正常翻到下一页
    await tester.drag(find.text('视频页面'), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(currentPage, 1);
    expect(find.text('下一页'), findsOneWidget);
  });

  testWidgets('首次启动权限清单清晰展示相册、足迹位置与快捷删除选项并按用户选择触发授权', (tester) async {
    final perm = _FakePermService();
    bool? requestedWithLocation;
    bool? requestedWithManageMedia;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.dark),
        home: Scaffold(
          body: PermissionStateView(
            access: MediaAccess.notDetermined,
            permissions: perm,
            onRequest:
                ({required includeLocation, required includeManageMedia}) {
                  requestedWithLocation = includeLocation;
                  requestedWithManageMedia = includeManageMedia;
                },
            onOpenSettings: () {},
            onSelectMore: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('开始前，需要你的授权'), findsOneWidget);
    expect(find.text('照片与视频'), findsOneWidget);
    expect(find.text('照片拍摄地点'), findsOneWidget);
    expect(find.text('应用内快捷删除'), findsOneWidget);
    expect(find.byType(AppSwitch), findsNWidgets(2));

    // 默认两项都勾选 -> 点击同意并开启应同时传入 true
    await tester.tap(find.text('同意并开启'));
    await tester.pumpAndSettle();
    expect(requestedWithLocation, isTrue);
    expect(requestedWithManageMedia, isTrue);

    // 关闭拍摄地点和快捷删除开关后再次点击 -> 两项均传 false
    await tester.tap(find.byType(AppSwitch).at(0));
    await tester.tap(find.byType(AppSwitch).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同意并开启'));
    await tester.pumpAndSettle();
    expect(requestedWithLocation, isFalse);
    expect(requestedWithManageMedia, isFalse);
  });

  testWidgets('顶部灵动轻提示：高频连点不排队、合并计数、绝不遮挡底部操作栏', (tester) async {
    addTearDown(dismissAppToast);
    var bottomTaps = 0;

    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: Builder(
            builder: (context) => Stack(
              children: [
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton(
                        onPressed: () => showAppToast(
                          context,
                          '已加入待删箱 1 张',
                          tone: AppToastTone.success,
                          mergeKey: 'trash_add',
                          mergeDelta: 1,
                          mergeText: (n) => '已加入待删箱 $n 张',
                        ),
                        child: const Text('快速加入待删'),
                      ),
                      FilledButton(
                        onPressed: () => showAppToast(
                          context,
                          '这张照片已受保护',
                          tone: AppToastTone.warning,
                        ),
                        child: const Text('触发警告'),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 16,
                  child: Center(
                    child: FilledButton(
                      onPressed: () => bottomTaps++,
                      child: const Text('底部 TabBar 按钮'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 连续快速点击 4 次“加入待删箱”
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.text('快速加入待删'));
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.pump(const Duration(milliseconds: 220));

    // 同类操作合并为唯一一条“已加入待删箱 4 张”，绝不排队
    expect(find.text('已加入待删箱 4 张'), findsOneWidget);
    expect(find.text('已加入待删箱 1 张'), findsNothing);

    // 位于屏幕顶部，远离底部 TabBar，底部按钮完全可点击
    final toastY = tester.getCenter(find.text('已加入待删箱 4 张')).dy;
    final bottomY = tester.getCenter(find.text('底部 TabBar 按钮')).dy;
    expect(toastY, lessThan(140));
    expect(bottomY - toastY, greaterThan(300));
    await tester.tap(find.text('底部 TabBar 按钮'));
    expect(bottomTaps, 1);

    // 另一类消息立刻就地覆盖旧消息，不排队等待
    await tester.tap(find.text('触发警告'));
    await tester.pump(const Duration(milliseconds: 220));
    expect(find.text('这张照片已受保护'), findsOneWidget);
    expect(find.text('已加入待删箱 4 张'), findsNothing);

    // 超过停留时长后干净退场，无任何残留队列
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();
    expect(find.text('这张照片已受保护'), findsNothing);
    expect(find.text('已加入待删箱 4 张'), findsNothing);
  });

  testWidgets('横图切换竖拍旋转视频：邻页与激活页画面居中 0px 跳变、旋转比例准确、底栏齐平', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(thumbCache.clear);

    final original = video.VideoPlayerPlatform.instance;
    final player = _TestPlayer();
    video.VideoPlayerPlatform.instance = player;
    const media = MethodChannel('com.fluttercandies/photo_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      media,
      (call) async => call.method == 'getMediaUrl' ? 'content://video/7' : null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(media, null);
      video.VideoPlayerPlatform.instance = original;
    });
    final created = DateTime(2026, 6, 1, 12, 0);
    final landscapePhoto = MediaItem(
      id: 'p_wide',
      asset: AssetEntity(
        id: 'p_wide',
        typeInt: AssetType.image.index,
        width: 1920,
        height: 1080,
        orientation: 0,
        createDateSecond: created.millisecondsSinceEpoch ~/ 1000,
        title: 'WIDE.JPG',
      ),
      createdAt: created,
      isVideo: false,
      width: 1920,
      height: 1080,
      durationMs: 0,
      title: 'WIDE.JPG',
      sizeBytes: 512000,
    );
    // Android 竖拍视频：MediaStore 原始宽高为 1920×1080 + orientation=90
    final rotatedPortraitVideo = MediaItem(
      id: 'v_tall',
      asset: AssetEntity(
        id: 'v_tall',
        typeInt: AssetType.video.index,
        width: 1920,
        height: 1080,
        duration: 8,
        orientation: 90,
        createDateSecond: created.millisecondsSinceEpoch ~/ 1000,
        title: 'TALL.MP4',
      ),
      createdAt: created,
      isVideo: true,
      width: 1920,
      height: 1080,
      durationMs: 8000,
      title: 'TALL.MP4',
      sizeBytes: 6 * 1024 * 1024,
    );

    expect(rotatedPortraitVideo.orientatedAspectRatio, closeTo(9 / 16, 0.001));
    thumbCache.put(landscapePhoto.id, 2048, _sampleJpg());
    thumbCache.put(rotatedPortraitVideo.id, 2048, _sampleJpg());

    await tester.pumpWidget(
      _wrap(
        MediaPager(
          items: [landscapePhoto, rotatedPortraitVideo],
          initial: 0,
          heroPrefix: 'smooth',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // 记录图片页底部操作胶囊的完整坐标矩形
    final photoActionsRect = tester.getRect(find.byType(PreviewActions));

    // 向左慢拖约 30%（未过中线）：先跨过 touchSlop 认领横向手势，再拖出右侧邻页 VideoSlidePreview
    final gesture = await tester.startGesture(const Offset(320, 420));
    await gesture.moveBy(const Offset(-25, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();

    // 滑动中途：底部操作栏唯一且横向/纵向坐标 0px 纹丝不动，只有中间媒体在滑动
    expect(find.byType(PreviewActions), findsOneWidget);
    final midDragActionsRect = tester.getRect(find.byType(PreviewActions));
    expect(midDragActionsRect.left, closeTo(photoActionsRect.left, 0.5));
    expect(midDragActionsRect.right, closeTo(photoActionsRect.right, 0.5));
    expect(midDragActionsRect.top, closeTo(photoActionsRect.top, 0.5));
    expect(midDragActionsRect.bottom, closeTo(photoActionsRect.bottom, 0.5));

    expect(find.byType(VideoSlidePreview), findsOneWidget);
    expect(find.byType(VideoViewerPage), findsNothing);
    final slideFrame = tester.getRect(
      find.descendant(
        of: find.byType(VideoSlidePreview),
        matching: find.byType(MediaThumb),
      ),
    );
    // 邻页竖拍视频封面已按旋转后 9:16 严格居中，不会被错压成 16:9 横条
    expect(slideFrame.height, greaterThan(slideFrame.width));
    expect(slideFrame.width / slideFrame.height, closeTo(9 / 16, 0.01));
    expect(slideFrame.center.dy, closeTo(844 / 2, 0.5));

    // 继续滑过中线并松手落稳进入 VideoViewerPage
    await gesture.moveBy(const Offset(-180, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.byType(VideoViewerPage), findsOneWidget);
    final activeFrame = tester.getRect(
      find.descendant(
        of: find.byType(VideoViewerPage),
        matching: find.byType(MediaThumb),
      ),
    );
    final videoActionsRect = tester.getRect(find.byType(PreviewActions));

    // 邻页 -> 激活页：画面尺寸与垂直中心 0px 跳变
    expect(activeFrame.size.width, closeTo(slideFrame.size.width, 0.5));
    expect(activeFrame.size.height, closeTo(slideFrame.size.height, 0.5));
    expect(activeFrame.center.dy, closeTo(slideFrame.center.dy, 0.5));

    // 图片页 -> 视频页：底部操作胶囊位置 0px 跳变
    expect(videoActionsRect.left, closeTo(photoActionsRect.left, 0.5));
    expect(videoActionsRect.bottom, closeTo(photoActionsRect.bottom, 0.5));
    expect(videoActionsRect.top, closeTo(photoActionsRect.top, 0.5));

    // 拖过中线再滑回，原播放器不能被封面替换或重新创建。
    expect(player.playing, isTrue);
    final initialState = tester.state(find.byType(VideoViewerPage));
    final reverse = await tester.startGesture(const Offset(50, 400));
    await reverse.moveBy(const Offset(25, 0));
    await tester.pump();
    await reverse.moveBy(const Offset(225, 0));
    await tester.pump();
    expect(find.byType(MediaViewerPage), findsOneWidget);
    expect(tester.state(find.byType(VideoViewerPage)), same(initialState));
    expect(player.disposals, 0);
    expect(player.playing, isTrue);
    await reverse.moveBy(const Offset(-220, 0));
    await reverse.up();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(VideoViewerPage)), same(initialState));
    expect(player.disposals, 0);
    final finish = await tester.startGesture(const Offset(50, 400));
    await finish.moveBy(const Offset(25, 0));
    await tester.pump();
    await finish.moveBy(const Offset(280, 0));
    await tester.pump();
    expect(player.disposals, 0);
    await finish.up();
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(initialState.mounted, isFalse);
    await tester.pump();
    expect(player.disposals, 1);
  });

  testWidgets('自动实况翻页冻结原帧，退回续播，手势期间不探测邻页或创建新播放器', (tester) async {
    SharedPreferences.setMockInitialValues({'option.motionAutoplay': true});
    final prefs = UserPreferences(await SharedPreferences.getInstance());
    final messenger = tester.binding.defaultBinaryMessenger;
    const motion = MethodChannel('cn.fanpian/motion');
    const live = MethodChannel('cn.fanpian/live');
    final calls = <String>[];
    int? token;
    messenger.setMockMethodCallHandler(motion, (call) async {
      calls.add('${call.method}:${call.arguments}');
      return call.method == 'probe' ? true : null;
    });
    messenger.setMockMethodCallHandler(live, (call) async {
      calls.add(call.method);
      if (call.method == 'play') {
        token = call.arguments['token'];
        return 87;
      }
      if (call.method == 'volume') {
        expect(call.arguments, {'token': token, 'sound': false});
      } else {
        expect(call.arguments, token);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(motion, null);
      messenger.setMockMethodCallHandler(live, null);
      prefs.dispose();
    });
    final items = [_item('live-a'), _item('live-b')];
    for (final item in items) {
      thumbCache.put(item.id, 2048, _sampleJpg());
    }
    await tester.pumpWidget(
      PreferenceScope(
        notifier: prefs,
        child: _wrap(MediaPager(items: items, initial: 0, heroPrefix: 'live')),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(calls, ['probe:live-a', 'warm:live-a', 'play']);
    await messenger.handlePlatformMessage(
      live.name,
      live.codec.encodeMethodCall(MethodCall('frame', [token, 1440, 1080])),
      null,
    );
    await tester.pump();
    bool frozen() => tester.widget<Texture>(find.byType(Texture)).freeze;
    expect(frozen(), isFalse);
    final before = tester.getRect(find.byType(MediaInfo));
    await tester.tap(find.byIcon(Icons.volume_up_rounded));
    await tester.pump();
    expect(prefs.get(Preference.motionSound), isFalse);
    expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);
    expect(tester.getRect(find.byType(MediaInfo)), before);
    expect(tester.widget<Texture>(find.byType(Texture)).textureId, 87);
    expect(calls.last, 'volume');
    Future<TestGesture> start() async {
      final drag = await tester.startGesture(const Offset(690, 300));
      await drag.moveBy(const Offset(-30, 0));
      await tester.pump();
      await drag.moveBy(const Offset(-160, 0));
      await tester.pump(const Duration(milliseconds: 350));
      expect(frozen(), isTrue);
      return drag;
    }

    final cancel = await start();
    expect(calls.last, 'freeze');
    await cancel.moveBy(const Offset(160, 0));
    await cancel.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
    expect(frozen(), isFalse);
    expect(calls.last, 'resume');
    final finish = await start();
    await finish.moveBy(const Offset(-360, 0));
    await tester.pump(const Duration(milliseconds: 350));
    expect(calls, [
      'probe:live-a',
      'warm:live-a',
      'play',
      'volume',
      'freeze',
      'resume',
      'freeze',
    ]);
    await finish.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 230));
    expect(
      calls,
      containsAllInOrder(['discard', 'probe:live-b', 'warm:live-b', 'play']),
    );
    expect(calls.where((e) => e == 'play').length, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('实况照片全屏即刻探测预热，长按 250ms 内快速起播，离开页面自动释放预热', (tester) async {
    const motionChannel = MethodChannel('cn.fanpian/motion');
    const liveChannel = MethodChannel('cn.fanpian/live');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final motionMethods = <String>[];
    final liveMethods = <String>[];

    messenger.setMockMethodCallHandler(motionChannel, (call) async {
      motionMethods.add(call.method);
      if (call.method == 'probe') return true;
      return null;
    });
    messenger.setMockMethodCallHandler(liveChannel, (call) async {
      liveMethods.add(call.method);
      if (call.method == 'play') return 77;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(motionChannel, null);
      messenger.setMockMethodCallHandler(liveChannel, null);
      thumbCache.clear();
    });

    final item = _item('motion_fast_99', title: 'MVIMG_0099.JPG');
    thumbCache.put(item.id, 2048, _sampleJpg());

    await tester.pumpWidget(_wrap(MediaViewerPage(item: item)));
    // 全屏无需苦等 200ms 才 probe，首帧微任务即可发现实况并自动发出 warm 预热
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.text('实况'), findsOneWidget);
    expect(motionMethods, containsAllInOrder(['probe', 'warm']));

    // 手指长按仅 250ms（旧版 500ms 根本不会触发）即迅速起播
    final center = tester.getCenter(find.byType(InteractiveViewer));
    await tester.pump(const Duration(seconds: 16));
    final hold = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 250));
    expect(motionMethods.where((m) => m == 'warm').length, greaterThan(1));
    await tester.pump();
    expect(liveMethods, ['play']);

    await hold.up();
    await tester.pump();
    expect(liveMethods, ['play', 'stop']);

    // 卸载页面后自动释放预热解码器
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(motionMethods.last, 'cool');
  });
}

class _TestPlayer extends video.VideoPlayerPlatform {
  int disposals = 0;
  bool playing = false;
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(video.VideoCreationOptions options) async => 7;
  @override
  Stream<video.VideoEvent> videoEventsFor(int playerId) {
    final events = StreamController<video.VideoEvent>(onCancel: () async {});
    events.add(
      video.VideoEvent(
        eventType: video.VideoEventType.initialized,
        duration: const Duration(seconds: 8),
        size: const Size(1080, 1920),
      ),
    );
    return events.stream;
  }

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> play(int playerId) async {
    playing = true;
  }

  @override
  Future<void> pause(int playerId) async {
    playing = false;
  }

  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(seconds: 1);
  @override
  Widget buildViewWithOptions(video.VideoViewOptions options) =>
      const SizedBox.expand();
  @override
  Future<void> dispose(int playerId) async {
    disposals++;
  }
}

class _FakePermService extends MediaPermissionService {
  bool manageRequested = false;

  @override
  Future<bool> supportsManageMedia() async => true;

  @override
  Future<bool> canManageMedia() async => false;

  @override
  Future<bool> requestManageMedia() async {
    manageRequested = true;
    return true;
  }
}
