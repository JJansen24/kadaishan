import 'dart:async';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/core/theme/theme_controller.dart';
import 'package:fanpian/core/user_preferences.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/media_repository.dart';
import 'package:fanpian/data/services/cloud_backup_service.dart';
import 'package:fanpian/data/services/media_permission_service.dart';
import 'package:fanpian/features/settings/view/cloud_backup_page.dart';
import 'package:fanpian/features/settings/view/settings_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePermission extends MediaPermissionService {
  const _FakePermission();

  @override
  Future<MediaAccess> current() async => MediaAccess.granted;

  @override
  Future<MediaAccess> request() async => MediaAccess.granted;

  @override
  Future<MediaAccess> requestForFootprint() async => MediaAccess.granted;
}

class _FakeRepo extends MediaRepository {
  _FakeRepo(this.albums);
  final List<AlbumItem> albums;

  @override
  Future<List<AlbumItem>> loadAlbums({
    RequestType type = RequestType.common,
  }) async => albums;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const validCode = 'FP1-ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijk012345';
  const backupCh = MethodChannel('cn.fanpian/backup');
  const controlCh = MethodChannel('cn.fanpian/backup-control');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() {
    messenger.setMockMethodCallHandler(backupCh, null);
    messenger.setMockMethodCallHandler(controlCh, null);
  });

  test('恢复码格式校验与错误码映射', () {
    expect(CloudBackupService.isValidCode(validCode), isTrue);
    expect(CloudBackupService.isValidCode('  $validCode\n'), isTrue);
    expect(CloudBackupService.isValidCode('FP1-short'), isFalse);
    expect(CloudBackupService.isValidCode('FP2-${'a' * 43}'), isFalse);
    expect(CloudBackupService.isValidCode('FP1-${'!' * 43}'), isFalse);
    for (final code in [
      'version',
      'code',
      'wifi',
      'full',
      'busy',
      'permission',
      'integrity',
      'storage',
      'empty',
      'file',
      'cancelled',
      'network',
      'server',
      'unsupported',
      'unknown',
    ]) {
      expect(CloudBackupException.describeError(code), isNotEmpty);
    }
  });

  testWidgets('未解锁校验、连接、按相簿备份、实时进度与恢复全流程', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final sp = await SharedPreferences.getInstance();
    final prefs = UserPreferences(sp);
    final calls = <MethodCall>[];
    final uploadGate = Completer<Map<String, Object?>>();

    messenger.setMockMethodCallHandler(backupCh, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'connect':
          return {
            'used': 12 * 1024 * 1024,
            'quota': 10000000000,
            'albums': [
              {'name': 'Camera', 'count': 2, 'bytes': 10 * 1024 * 1024},
            ],
          };
        case 'plan':
          return {
            'count': 5,
            'bytes': 25 * 1024 * 1024,
            'location': false,
          };
        case 'upload':
          return uploadGate.future;
        case 'restore':
          return {
            'used': 30 * 1024 * 1024,
            'quota': 10000000000,
            'albums': [
              {'name': 'Camera', 'count': 5, 'bytes': 25 * 1024 * 1024},
            ],
            'done': 2,
            'skipped': 0,
            'remaining': 0,
            'reason': '',
          };
        case 'lock':
          return null;
      }
      return null;
    });
    final controlCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(controlCh, (call) async {
      controlCalls.add(call);
      return null;
    });

    final repo = _FakeRepo(const [
      AlbumItem(
        id: 'bucket-cam',
        name: 'Camera',
        count: 5,
        cover: null,
        lastModified: null,
      ),
      AlbumItem(
        id: 'bucket-wx',
        name: 'WeiXin',
        count: 3,
        cover: null,
        lastModified: null,
      ),
    ]);

    await tester.pumpWidget(
      PreferenceScope(
        notifier: prefs,
        child: MaterialApp(
          theme: AppTheme.build(AppColors.light),
          home: CloudBackupPage(
            repository: repo,
            permission: const _FakePermission(),
          ),
        ),
      ),
    );

    // 1. 非法恢复码不会触发通道调用
    await tester.enterText(find.byType(TextField), 'bad-code');
    await tester.tap(find.text('连接私有备份空间'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);

    // 2. 合法恢复码连接成功，展示配额、本机相簿和云端已有提示
    await tester.enterText(find.byType(TextField), validCode);
    await tester.tap(find.text('连接私有备份空间'));
    await tester.pumpAndSettle();

    expect(calls.first.method, 'connect');
    expect(calls.first.arguments['wifi'], isTrue);
    expect(find.text('私有备份空间'), findsOneWidget);
    expect(find.text('相机胶卷'), findsOneWidget);
    expect(find.text('云端已有 2 项'), findsOneWidget);
    expect(find.text('微信'), findsOneWidget);

    // 3. 勾选「相机胶卷」，核对并启动加密备份
    await tester.tap(find.text('相机胶卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('核对并备份'));
    await tester.pumpAndSettle();

    expect(calls.any((c) => c.method == 'plan'), isTrue);
    expect(find.text('确认加密备份？'), findsOneWidget);
    expect(find.text('尚未开启媒体位置权限'), findsOneWidget);

    await tester.tap(find.text('开始加密备份'));
    await tester.pump();
    expect(find.text('正在加密上传原件'), findsOneWidget);

    // 4. 原生侧回报实时进度
    await messenger.handlePlatformMessage(
      controlCh.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('progress', {
          'index': 3,
          'total': 5,
          'bytes': 15 * 1024 * 1024,
          'size': 25 * 1024 * 1024,
        }),
      ),
      (_) {},
    );
    await tester.pump();
    expect(find.text('第 3 / 5 项'), findsOneWidget);

    // 5. 完成上传，显示结果横幅
    uploadGate.complete({
      'used': 30 * 1024 * 1024,
      'quota': 10000000000,
      'albums': [
        {'name': 'Camera', 'count': 5, 'bytes': 25 * 1024 * 1024},
      ],
      'done': 3,
      'skipped': 2,
      'remaining': 0,
      'reason': '',
    });
    await tester.pumpAndSettle();
    expect(find.text('备份完成'), findsOneWidget);
    expect(find.text('本次备份 3 项 · 跳过已存在 2 项'), findsOneWidget);

    // 6. 切换至「从云端恢复」，勾选相簿并确认恢复
    await tester.tap(find.text('从云端恢复 (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('相机胶卷'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始恢复'));
    await tester.pumpAndSettle();
    expect(find.text('从云端恢复原件？'), findsOneWidget);
    await tester.tap(find.text('开始恢复').last);
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'restore'), isTrue);
    expect(find.text('恢复完成'), findsOneWidget);

    // 7. 点击锁定，清空并回到输入界面
    await tester.tap(find.byTooltip('锁定退出'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(calls.last.method, 'lock');
    expect(find.text('连接私有备份空间'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('传输中停止触发 cancel，深色窄屏无异常且设置页可进入', (tester) async {
    tester.view.physicalSize = const Size(350, 770);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final prefs = UserPreferences(sp);
    final pendingUpload = Completer<Map<String, Object?>>();
    var cancelled = false;
    var locked = false;

    messenger.setMockMethodCallHandler(backupCh, (call) async {
      switch (call.method) {
        case 'connect':
          return {'used': 0, 'quota': 10000000000, 'albums': <Object?>[]};
        case 'plan':
          return {'count': 2, 'bytes': 4 * 1024 * 1024, 'location': true};
        case 'upload':
          return pendingUpload.future;
        case 'lock':
          locked = true;
          return null;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(controlCh, (call) async {
      if (call.method == 'cancel') {
        cancelled = true;
        if (!pendingUpload.isCompleted) {
          pendingUpload.complete({
            'used': 0,
            'quota': 10000000000,
            'albums': <Object?>[],
            'done': 0,
            'skipped': 0,
            'remaining': 2,
            'reason': 'cancelled',
          });
        }
      }
      return null;
    });

    await tester.pumpWidget(
      PreferenceScope(
        notifier: prefs,
        child: MaterialApp(
          theme: AppTheme.build(AppColors.dark),
          home: CloudBackupPage(
            repository: _FakeRepo(const [
              AlbumItem(
                id: 'b1',
                name: 'Screenshots',
                count: 2,
                cover: null,
                lastModified: null,
              ),
            ]),
            permission: const _FakePermission(),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), validCode);
    await tester.tap(find.text('连接私有备份空间'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('截图'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('核对并备份'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始加密备份'));
    await tester.pump();

    await tester.tap(find.text('停止'));
    await tester.pumpAndSettle();
    expect(cancelled, isTrue);
    expect(find.text('已停止备份'), findsOneWidget);

    // 卸载页面自动调用 lock
    await tester.pumpWidget(const SizedBox.shrink());
    expect(locked, isTrue);
    expect(tester.takeException(), isNull);

    // 验证「我的」设置页包含加密云备份入口
    await tester.pumpWidget(
      PreferenceScope(
        notifier: prefs,
        child: MaterialApp(
          theme: AppTheme.build(AppColors.dark),
          home: SettingsPage(
            theme: ThemeController(store: sp),
            initial: (limit: 16, sort: SortMode.newest, favorite: false),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('加密云备份'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('加密云备份'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
