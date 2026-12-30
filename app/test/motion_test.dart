import 'package:fanpian/core/theme/app_motion.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/widgets/action_feedback.dart';
import 'package:fanpian/widgets/drag_dismiss.dart';
import 'package:fanpian/widgets/press_feedback.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _open(WidgetTester t, {bool reduced = false}) async {
  await t.pumpWidget(
    MaterialApp(
      builder: (_, child) => MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: child!,
      ),
      navigatorObservers: [PanelDepthObserver()],
      theme: AppTheme.build(AppColors.dark),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (ctx) => SizedBox(
                height: 400,
                child: Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('关闭'),
                  ),
                ),
              ),
            ),
            child: const Text('展开'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('展开'));
  await t.pump();
}

void main() {
  final sheet = find.byType(BottomSheet);
  testWidgets('页面深度只跟随弹层，拖动撤回和动画打断后恢复原尺寸', (t) async {
    await _open(t);
    double scale() => t
        .renderObject(find.text('展开', skipOffstage: false))
        .getTransformTo(null)
        .entry(0, 0);
    await t.pump(const Duration(milliseconds: 100));
    expect(scale(), inExclusiveRange(.972, 1));
    await t.pumpAndSettle();
    expect(scale(), closeTo(.972, .001));
    final finger = await t.startGesture(
      t.getCenter(sheet) + const Offset(0, 80),
    );
    await finger.moveBy(const Offset(0, 55));
    await t.pump();
    expect(scale(), inExclusiveRange(.972, 1));
    await finger.cancel();
    await t.pumpAndSettle();
    expect(scale(), closeTo(.972, .001));
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    expect(scale(), 1);
  });

  testWidgets('批量进度只滚动到实际数字，减弱动态时直接替换', (t) async {
    Future<void> display(int count, {bool reduced = false}) => t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Center(child: RollingCount(count)),
        ),
      ),
    );
    await display(1);
    await display(66);
    await t.pump(const Duration(milliseconds: 90));
    expect(find.text('1'), findsOneWidget);
    expect(find.text('66'), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    await display(7, reduced: true);
    expect(find.text('66'), findsNothing);
    expect(find.text('7'), findsOneWidget);
  });
  testWidgets('弹层出入都有中间帧，退出时从原位向下移动', (t) async {
    await _open(t);
    double y() => t.getTopLeft(sheet).dy;
    await t.pump(const Duration(milliseconds: 95));
    final entering = y();
    await t.pumpAndSettle();
    final top = y();
    expect(entering, inExclusiveRange(top + 25, top + 370));
    await t.tap(find.text('关闭'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 145));
    expect(y(), inExclusiveRange(top + 35, top + 315));
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('短拉松手逐渐回位，可在回弹途中再次接住并拖到底', (t) async {
    await _open(t);
    await t.pumpAndSettle();
    double y() => t.getTopLeft(sheet).dy;
    final top = y();
    final start = t.getCenter(sheet) + const Offset(0, 85);
    final first = await t.startGesture(start);
    await first.moveBy(const Offset(0, 43));
    await t.pump();
    expect(y() - top, closeTo(43, 1));
    await first.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 55));
    final returning = y();
    expect(returning, inExclusiveRange(top + 2, top + 42));
    final next = await t.startGesture(start);
    await next.moveBy(const Offset(0, 30));
    await t.pump();
    expect(y() - returning, closeTo(30, 1));
    await next.moveBy(const Offset(0, 90));
    await t.pump();
    final release = y();
    await next.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 90));
    expect(y(), inExclusiveRange(release + 5, top + 395));
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
  });

  testWidgets('减少动态效果时弹层直接就位', (t) async {
    await _open(t, reduced: true);
    await t.pump();
    expect(t.getTopLeft(sheet).dy, closeTo(200, 1));
    await t.tap(find.text('关闭'));
    await t.pump();
    await t.pump();
    expect(sheet, findsNothing);
  });

  testWidgets('按钮轻点立即响应，缩放不重建内容，滑开取消按压', (t) async {
    var taps = 0, builds = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressFeedback(
              child: Builder(
                builder: (_) {
                  builds++;
                  return GestureDetector(
                    onTap: () => taps++,
                    child: const SizedBox.square(
                      dimension: 60,
                      child: Text('按下'),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    final button = find.text('按下');
    double scale() => t.renderObject(button).getTransformTo(null).entry(0, 0);
    await t.tap(button);
    expect(taps, 1);
    await t.pump();
    await t.pump(const Duration(milliseconds: 55));
    expect(scale(), lessThan(.98));
    await t.pumpAndSettle();
    expect(scale(), 1);
    final drag = await t.startGesture(t.getCenter(button));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await drag.moveBy(const Offset(0, 90));
    await t.pumpAndSettle();
    expect(scale(), 1);
    await drag.up();
    expect(taps, 1);
    expect(builds, 1);
  });
}
