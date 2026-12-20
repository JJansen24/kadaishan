import 'package:fanpian/widgets/tab_switcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('切换 Tab 时旧页立即隐藏，新页上浮进入', (tester) async {
    var index = 0;
    late StateSetter setState;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setStateFn) {
            setState = setStateFn;
            return Scaffold(
              body: TabSwitcher(
                index: index,
                children: const [
                  ColoredBox(color: Colors.red),
                  ColoredBox(color: Colors.blue),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final page0 = find.byKey(const ValueKey(0));
    final page1 = find.byKey(const ValueKey(1));
    Finder opacityOf(Finder page) =>
        find.descendant(of: page, matching: find.byType(Opacity));
    Finder slideOf(Finder page) =>
        find.descendant(of: page, matching: find.byType(FractionalTranslation));

    expect(tester.widget<Opacity>(opacityOf(page0)).opacity, 1);
    expect(tester.widget<Opacity>(opacityOf(page1)).opacity, 0);

    setState(() => index = 1);
    await tester.pump();
    // 旧页立即隐藏，新页立即显示；随后只做新页上浮。
    expect(tester.widget<Opacity>(opacityOf(page0)).opacity, 0);
    expect(tester.widget<Opacity>(opacityOf(page1)).opacity, 1);

    final startDy = tester
        .widget<FractionalTranslation>(slideOf(page1))
        .translation
        .dy;
    expect(startDy, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 100));
    final midDy = tester
        .widget<FractionalTranslation>(slideOf(page1))
        .translation
        .dy;
    expect(midDy, greaterThan(0));
    expect(midDy, lessThan(startDy));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FractionalTranslation>(slideOf(page1)).translation.dy,
      0,
    );
    expect(tester.takeException(), isNull);
  });
}
