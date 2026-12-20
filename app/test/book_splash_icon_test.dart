import 'package:fanpian/widgets/book_splash_icon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('翻篇图标分层渲染，翻页到正面/背面都不抛异常', (tester) async {
    Future<void> render(double turn, double pulse) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 200,
              height: 200,
              child: BookSplashIcon(pageTurn: turn, starPulse: pulse),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BookSplashIcon), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await render(0, 0);
    await render(.5, 1);
    await render(.95, 0);
  });
}
