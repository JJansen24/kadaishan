import 'dart:io';

import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/widgets/drag_dismiss.dart';
import 'package:fanpian/widgets/gif_photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

class _GifAsset extends AssetEntity {
  _GifAsset()
    : super(id: 'test', typeInt: 1, width: 60, height: 60, title: 'sample.GIF');
  final reads = ValueNotifier(0);

  @override
  Future<File?> get file async {
    reads.value++;
    return null;
  }
}

void main() {
  testWidgets('列表先滚动，内容区下拉可取消或松手关闭', (tester) async {
    final controller = ScrollController(initialScrollOffset: 260);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => SizedBox(
                  height: 450,
                  child: ListView.builder(
                    controller: controller,
                    itemCount: 60,
                    itemExtent: 58,
                    itemBuilder: (_, i) => Text('第$i项'),
                  ),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    final top = tester.getTopLeft(list).dy;
    await tester.timedDrag(
      list,
      const Offset(0, 110),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, lessThan(260));
    expect(tester.getTopLeft(list).dy, top);
    controller.jumpTo(0);
    await tester.pumpAndSettle();
    for (final cancel in [true, false]) {
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, 30));
      await gesture.moveBy(const Offset(0, 105));
      await tester.pump();
      expect(tester.getTopLeft(list).dy, greaterThan(top + 80));
      if (cancel) await gesture.moveBy(const Offset(0, -99));
      await gesture.up();
      await tester.pumpAndSettle();
      if (cancel) expect(tester.getTopLeft(list).dy, top);
    }
    expect(list, findsNothing);
  });

  testWidgets('GIF 只在可见且翻页落定后读取原图，加载失败保留封面', (tester) async {
    final asset = _GifAsset();
    final item = MediaItem.fromAsset(asset);
    expect(item.isGif, isTrue);
    expect(
      MediaItem.fromStore({
        'id': '2',
        'mime': 'image/gif',
        'created': 1,
        'duration': 0,
        'width': 1,
        'height': 1,
        'orientation': 0,
        'modified': 1,
        'bytes': 40,
      }).isGif,
      isTrue,
    );
    Future<void> show(bool enabled, bool paging) async {
      await tester.pumpWidget(
        MaterialApp(
          home: TickerMode(
            enabled: enabled,
            child: GifPhoto(
              item: item,
              fit: BoxFit.contain,
              paging: paging,
              poster: const Text('封面'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 140));
    }

    await show(true, true);
    await show(false, false);
    expect(asset.reads.value, 0);
    await show(true, false);
    expect(asset.reads.value, 1);
    expect(find.text('封面'), findsOneWidget);
  });
}
