import 'package:fanpian/core/app_haptics.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/user_preferences.dart';
import 'package:fanpian/widgets/glass_tab_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('cn.fanpian/haptics');

  testWidgets('重复点击当前标签不振动，选择只反馈一次，关闭后不再触发', (t) async {
    SharedPreferences.setMockInitialValues({});
    final settings = UserPreferences(await SharedPreferences.getInstance());
    final calls = <Object?>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    int selected = 0;
    await t.pumpWidget(
      PreferenceScope(
        notifier: settings,
        child: MaterialApp(
          theme: AppTheme.build(AppColors.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => GlassTabBar(
                index: 0,
                onChanged: (i) {
                  selected = i;
                  // 模拟同一次点击还触发业务回调。
                  AppHaptics.select(context);
                },
                onProfile: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('整理'));
    expect(calls, isEmpty);
    await t.tap(find.text('相似'));
    expect(selected, 1);
    expect(calls, ['select']);
    await settings.set(Preference.haptics, false);
    await t.pumpAndSettle();
    await t.tap(find.text('足迹'));
    expect(selected, 2);
    expect(calls, hasLength(1));
  });

  testWidgets('已关闭触感反馈时不发送操作确认', (t) async {
    SharedPreferences.setMockInitialValues({'option.haptics': false});
    final settings = UserPreferences(await SharedPreferences.getInstance());
    final calls = <Object?>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await t.pumpWidget(
      PreferenceScope(notifier: settings, child: const SizedBox()),
    );
    final ctx = t.element(find.byType(SizedBox));
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      throw PlatformException(code: 'touch_unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 90)),
    );
    AppHaptics.confirm(ctx);
    expect(calls, isEmpty);
    await settings.set(Preference.haptics, true);
    AppHaptics.confirm(ctx);
    await t.pump();
    expect(calls, ['confirm', 'HapticFeedbackType.lightImpact']);
  });

  testWidgets('长按实况仍走系统轻振，不额外触发原生点击', (t) async {
    final calls = <Object?>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await t.pumpWidget(const SizedBox());
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 90)),
    );
    AppHaptics.motionHold(t.element(find.byType(SizedBox)));
    await t.pump();
    expect(calls, ['HapticFeedbackType.selectionClick']);
  });
}
