import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/widgets/launch_transition.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('启动过渡按总时长结束并回调', (tester) async {
    var finished = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              const Center(child: Text('首页')),
              LaunchTransition(
                duration: const Duration(milliseconds: 400),
                onFinished: () => finished = true,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('首页'), findsOneWidget);
    expect(finished, isFalse);
    await tester.pump(const Duration(milliseconds: 200));
    expect(finished, isFalse);
    await tester.pump(const Duration(milliseconds: 220));
    expect(finished, isTrue);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
