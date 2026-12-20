import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/widgets/glass_tab_bar.dart';
import 'package:fanpian/widgets/tab_switcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('四个标签在胶囊内，我的独立等高且不切换标签', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: GlassTabBar(
              index: 0,
              onChanged: (_) => fail('不应切换页面'),
              onProfile: () => opened = true,
            ),
          ),
        ),
      ),
    );
    final pill = find.byWidgetPredicate(
      (w) =>
          w is Material &&
          w.type == MaterialType.canvas &&
          w.shape is StadiumBorder,
    );
    final profile = find.byWidgetPredicate(
      (w) => w is Material && w.shape is CircleBorder,
    );
    final left = tester.getRect(pill), right = tester.getRect(profile);
    expect(left.height, right.height);
    expect(right.width, right.height);
    expect(right.left - left.right, greaterThanOrEqualTo(8));
    for (final item in GlassTabBar.items) {
      expect(left.contains(tester.getCenter(find.text(item.$3))), true);
    }
    await tester.tap(find.byTooltip('我的'));
    expect(opened, true);
  });
  testWidgets('标签交接时保留旧页，快速反向切换不丢状态，不触发旧页点击', (tester) async {
    var index = 0;
    var taps = 0;
    late StateSetter change;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: StatefulBuilder(
          builder: (context, update) {
            change = update;
            return Scaffold(
              body: Column(
                children: [
                  Expanded(
                    child: TabSwitcher(
                      index: index,
                      children: [
                        ListView.builder(
                          itemExtent: 60,
                          itemCount: 100,
                          itemBuilder: (_, i) => Text('条目$i'),
                        ),
                        GestureDetector(
                          onTap: () => taps++,
                          child: const ColoredBox(color: Colors.blue),
                        ),
                        const Center(child: Text('足迹页面')),
                        const Center(child: Text('相簿页面')),
                      ],
                    ),
                  ),
                  GlassTabBar(
                    onProfile: () {},
                    index: index,
                    onChanged: (i) => update(() => index = i),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -420));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    final offset = position.pixels;
    expect(offset, greaterThan(0));
    await tester.tap(find.text('相似'));
    await tester.pump();
    expect(find.byType(ListView), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 75));
    final opacity = find.descendant(
      of: find.byType(TabSwitcher),
      matching: find.byType(Opacity),
    );
    expect(
      tester
          .widgetList<Opacity>(opacity)
          .where((o) => o.opacity > 0 && o.opacity < 1),
      hasLength(2),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ListView), findsNothing);
    await tester.tap(find.text('足迹'));
    await tester.pump();
    await tester.tapAt(const Offset(100, 120));
    expect(taps, 0);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.text('相簿'));
    await tester.pumpAndSettle();
    expect(find.text('相簿页面'), findsOneWidget);
    change(() => index = 0);
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels,
      offset,
    );
  });

  testWidgets('减少动态效果时立即切换', (tester) async {
    Widget page(int index) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: TabSwitcher(
          index: index,
          children: const [Text('一'), Text('二')],
        ),
      ),
    );
    await tester.pumpWidget(page(0));
    await tester.pumpWidget(page(1));
    expect(find.text('一'), findsNothing);
    expect(find.text('二'), findsOneWidget);
  });
}
