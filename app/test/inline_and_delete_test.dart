import 'dart:convert';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/repositories/trash_bin.dart';
import 'package:fanpian/data/services/media_permission_service.dart';
import 'package:fanpian/features/organize/widgets/swipe_card_stack.dart';
import 'package:fanpian/features/trash/view/trash_bin_page.dart';
import 'package:fanpian/features/viewer/media_viewer_page.dart';
import 'package:fanpian/features/viewer/video_viewer_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'index_and_cards_test.dart' show photo;

class _Permissions extends MediaPermissionService {
  DeleteConfirmation mode = DeleteConfirmation.systemWithSettings;
  @override
  Future<DeleteConfirmation> deleteConfirmation() async => mode;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const probe = MethodChannel('cn.fanpian/motion');
  const live = MethodChannel('cn.fanpian/live');
  const pm = MethodChannel('com.fluttercandies/photo_manager');
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(pm, (call) async => null);
  });
  tearDown(() {
    for (final channel in [probe, live, pm]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  for (final full in [false, true]) {
    testWidgets('${full ? '大图' : '整理卡片'}长按原位播放，松手恢复，迟到的首帧不会重新播放', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(probe, (_) async => true);
      messenger.setMockMethodCallHandler(live, (call) async {
        calls.add(call);
        return call.method == 'play' ? 1234 : null;
      });
      final item = photo(full ? '10' : '11');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(AppColors.light),
          home: full
              ? MediaViewerPage(item: item)
              : Scaffold(
                  body: SwipeCardStack(
                    current: item,
                    onTapCard: () => fail('不应打开大图'),
                    onDecision: (_) => fail('不应做出整理决策'),
                  ),
                ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('实况'), findsOneWidget);
      final gesture = await tester.startGesture(const Offset(333, 300));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(calls.single.method, 'play');
      expect(calls.single.arguments['sound'], isTrue);
      final token = calls.first.arguments['token'];
      Future<void> frame() async {
        await messenger.handlePlatformMessage(
          live.name,
          live.codec.encodeMethodCall(MethodCall('frame', [token, 1280, 720])),
          (_) {},
        );
        await tester.pump();
      }

      await frame();
      expect(find.byType(Texture), findsOneWidget);
      expect(find.byType(VideoViewerPage), findsNothing);
      await gesture.up();
      await tester.pump();
      expect(calls.last.method, 'stop');
      expect(calls.last.arguments, token);
      await frame();
      expect(find.byType(Texture), findsNothing);

      await tester.tap(find.text('实况'));
      await tester.pump();
      expect(calls.last.method, 'play');
      final replay = calls.last.arguments['token'];
      expect(replay, isNot(token));
      await frame();
      expect(find.byType(Texture), findsNothing);
      await messenger.handlePlatformMessage(
        live.name,
        live.codec.encodeMethodCall(MethodCall('ended', [replay])),
        (_) {},
      );
      await tester.pump();
      expect(calls.last.method, 'stop');
      expect(calls.last.arguments, replay);
    });
  }

  testWidgets('系统确认不叠加应用弹窗，取消后项目保留，授权变化时重新检查', (tester) async {
    final permissions = _Permissions();
    final trash = TrashBin();
    await trash.add('123');
    int calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: TrashBinPage(
          trash: trash,
          permissions: permissions,
          onCommit: (ids) async {
            calls++;
            expect(ids, ['123']);
            return 0;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('改用应用内确认'), findsOneWidget);
    await tester.tap(find.text('删除 1 项'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('永久删除'), findsNothing);
    expect(trash.count, 1);
    permissions.mode = DeleteConfirmation.inApp;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除 1 项'));
    await tester.pumpAndSettle();
    expect(find.text('彻底删除这项内容'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
    expect(find.text('永久删除'), findsOneWidget);
    expect(calls, 1);
    await tester.tap(find.text('再想想'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(trash.count, 1);
    await tester.tap(find.text('删除 1 项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('永久删除'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('旧版待删记录独立保留，按原因和日期查看，重启后仍可还原新增整批', (t) async {
    final sp = await SharedPreferences.getInstance();
    final now = DateTime.now();
    await sp.setString(
      'trash_bin_v1',
      jsonEncode([
        for (final id in ['1', '2'])
          {'id': id, 'at': now.millisecondsSinceEpoch, 'size': 1},
      ]),
    );
    final bin = TrashBin();
    await bin.load();
    expect(bin.items.map((e) => e.batchKey).toSet(), hasLength(2));
    await bin.addAll([
      for (final id in ['3', '4'])
        PendingDelete(
          id: id,
          addedAt: now,
          sizeBytes: 5,
          source: '批量整理',
          reason: '截图',
        ),
    ]);
    final trash = TrashBin();
    await trash.load();
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: TrashBinPage(
          trash: trash,
          permissions: _Permissions(),
          onCommit: (ids) async => fail('还原不能触发删除'),
        ),
      ),
    );
    await t.pumpAndSettle();
    for (final label in ['按日期', '按原因', '按批次']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      if (label == '按原因') expect(find.textContaining('截图'), findsOneWidget);
    }
    await t.tap(find.text('还原整批').first);
    await t.pumpAndSettle();
    final restored = TrashBin();
    await restored.load();
    expect(restored.ids, ['1', '2']);
  });
}
