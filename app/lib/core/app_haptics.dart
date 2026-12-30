import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'user_preferences.dart';

/// 仅在操作被接受时调用。共用一个很短的间隔，防止菜单和业务回调重复反馈。
abstract final class AppHaptics {
  static final _last = Stopwatch();
  static const _android = MethodChannel('cn.fanpian/haptics');

  static void select(BuildContext context) =>
      _play(context, 'select', HapticFeedback.selectionClick);
  static void confirm(BuildContext context) =>
      _play(context, 'confirm', HapticFeedback.lightImpact);

  // 实况长按沿用原来的系统轻振，不随点击和划卡的适配改变手感。
  static void motionHold(BuildContext context) =>
      _play(context, null, HapticFeedback.selectionClick);

  static void _play(
    BuildContext context,
    String? action,
    Future<void> Function() feedback,
  ) {
    if (!context.mounted || !Preference.haptics.read(context)) return;
    if (_last.isRunning && _last.elapsedMilliseconds < 80) return;
    _last
      ..reset()
      ..start();
    unawaited(_send(action, feedback));
  }

  static Future<void> _send(
    String? action,
    Future<void> Function() fallback,
  ) async {
    try {
      if (action != null && defaultTargetPlatform == TargetPlatform.android) {
        try {
          await _android.invokeMethod<void>(action);
          return;
        } on MissingPluginException {
          // 旧宿主不提供此通道。
        } on PlatformException {
          // 仅原生调用失败时回退，系统主动静音时不补振。
        }
      }
      await fallback();
    } on PlatformException catch (e) {
      debugPrint('Haptics unavailable: ${e.code}');
    } on MissingPluginException {
      // 没有振动服务也不影响操作。
    }
  }
}
