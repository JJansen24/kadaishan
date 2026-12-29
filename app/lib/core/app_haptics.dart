import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'user_preferences.dart';

/// 仅在操作被接受时调用。共用一个很短的间隔，防止菜单和业务回调重复反馈。
abstract final class AppHaptics {
  static final _last = Stopwatch();

  static void select(BuildContext context) =>
      _play(context, HapticFeedback.selectionClick);
  static void confirm(BuildContext context) =>
      _play(context, HapticFeedback.lightImpact);

  static void _play(BuildContext context, Future<void> Function() feedback) {
    if (!context.mounted || !Preference.haptics.read(context)) return;
    if (_last.isRunning && _last.elapsedMilliseconds < 80) return;
    _last
      ..reset()
      ..start();
    unawaited(feedback());
  }
}
