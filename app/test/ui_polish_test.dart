import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/organize/widgets/date_picker_sheet.dart';
import 'package:fanpian/features/viewer/media_viewer_page.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';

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
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);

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
}
