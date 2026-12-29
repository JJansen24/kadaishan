import 'dart:async';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme/app_motion.dart';

import '../core/theme/app_theme.dart';

/// 轻提示语义类型。
enum AppToastTone { info, success, warning, error }

/// 全站统一的顶部悬浮灵动胶囊轻提示。
///
/// 设计要点：
/// 1. 固定于状态栏正下方居中悬浮，绝不遮挡底部 TabBar 与页面底栏操作按钮；
/// 2. 全局单槽位、零队列积压：连续高频操作会立即就地刷新内容并重置倒计时；
/// 3. 支持同类操作自动合并计数（如连续加入待删箱自动累加张数）；
/// 4. 空白区域完全穿透交互，胶囊支持向上轻滑即刻关闭。
void showAppToast(
  BuildContext context,
  String message, {
  AppToastTone tone = AppToastTone.info,
  IconData? icon,
  Duration? duration,
  String? mergeKey,
  int mergeDelta = 0,
  String Function(int total)? mergeText,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null || !overlay.mounted) return;
  final effectiveDuration =
      duration ??
      switch (tone) {
        AppToastTone.info ||
        AppToastTone.success => const Duration(milliseconds: 1600),
        AppToastTone.warning ||
        AppToastTone.error => const Duration(milliseconds: 2200),
      };
  _AppToastManager.show(
    overlay: overlay,
    message: message,
    tone: tone,
    icon: icon,
    duration: effectiveDuration,
    mergeKey: mergeKey,
    mergeDelta: mergeDelta,
    mergeText: mergeText,
  );
}

/// 立即关闭当前正在显示的轻提示（若存在）。
void dismissAppToast() => _AppToastManager.dismiss();

class _AppToastManager {
  static _ActiveToast? _active;

  static void show({
    required OverlayState overlay,
    required String message,
    required AppToastTone tone,
    required IconData? icon,
    required Duration duration,
    required String? mergeKey,
    required int mergeDelta,
    required String Function(int total)? mergeText,
  }) {
    final current = _active;
    if (current != null &&
        current.overlay == overlay &&
        current.overlay.mounted &&
        current.key.currentState != null &&
        current.key.currentState!.mounted) {
      var nextMessage = message;
      if (mergeKey != null &&
          mergeKey == current.mergeKey &&
          mergeDelta > 0 &&
          mergeText != null) {
        current.mergeTotal += mergeDelta;
        nextMessage = mergeText(current.mergeTotal);
      } else {
        current.mergeKey = mergeKey;
        current.mergeTotal = mergeDelta;
      }
      current.key.currentState!.update(
        message: nextMessage,
        tone: tone,
        icon: icon,
        duration: duration,
      );
      return;
    }

    dismiss();

    final key = GlobalKey<_AppToastOverlayState>();
    late final _ActiveToast handle;
    final entry = OverlayEntry(
      builder: (_) => _AppToastOverlay(
        key: key,
        initialMessage: message,
        initialTone: tone,
        initialIcon: icon,
        initialDuration: duration,
        onFinished: () => _removeHandle(handle),
        onDisposed: () {
          if (_active == handle) _active = null;
        },
      ),
    );
    handle = _ActiveToast(
      overlay: overlay,
      entry: entry,
      key: key,
      mergeKey: mergeKey,
      mergeTotal: mergeDelta,
    );
    _active = handle;
    overlay.insert(entry);
  }

  static void dismiss() {
    final current = _active;
    _active = null;
    if (current == null) return;
    current.key.currentState?.cancelTimer();
    try {
      if (current.entry.mounted) current.entry.remove();
    } catch (_) {
      // Overlay 已被销毁时安全忽略
    }
  }

  static void _removeHandle(_ActiveToast handle) {
    if (_active == handle) _active = null;
    try {
      if (handle.entry.mounted) handle.entry.remove();
    } catch (_) {
      // 安全忽略
    }
  }
}

class _ActiveToast {
  _ActiveToast({
    required this.overlay,
    required this.entry,
    required this.key,
    required this.mergeKey,
    required this.mergeTotal,
  });

  final OverlayState overlay;
  final OverlayEntry entry;
  final GlobalKey<_AppToastOverlayState> key;
  String? mergeKey;
  int mergeTotal;
}

class _AppToastOverlay extends StatefulWidget {
  const _AppToastOverlay({
    super.key,
    required this.initialMessage,
    required this.initialTone,
    required this.initialIcon,
    required this.initialDuration,
    required this.onFinished,
    required this.onDisposed,
  });

  final String initialMessage;
  final AppToastTone initialTone;
  final IconData? initialIcon;
  final Duration initialDuration;
  final VoidCallback onFinished;
  final VoidCallback onDisposed;

  @override
  State<_AppToastOverlay> createState() => _AppToastOverlayState();
}

class _AppToastOverlayState extends State<_AppToastOverlay>
    with TickerProviderStateMixin {
  late String _message = widget.initialMessage;
  late AppToastTone _tone = widget.initialTone;
  late IconData? _icon = widget.initialIcon;
  late final AnimationController _enter;
  late final _progress = _enter.drive(CurveTween(curve: AppMotion.travel));
  late final AnimationController _pulse;
  Timer? _timer;
  double _dragDy = 0;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: AppMotion.menu,
      reverseDuration: const Duration(milliseconds: 240),
    );
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _enter.forward();
    _scheduleHide(widget.initialDuration);
  }

  void cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _scheduleHide(Duration duration) {
    _timer?.cancel();
    _timer = Timer(duration, _hide);
  }

  void update({
    required String message,
    required AppToastTone tone,
    required IconData? icon,
    required Duration duration,
  }) {
    if (!mounted) return;
    _closing = false;
    setState(() {
      _message = message;
      _tone = tone;
      _icon = icon;
      _dragDy = 0;
    });
    if (_enter.status != AnimationStatus.completed) {
      _enter.forward();
    }
    if (!MediaQuery.disableAnimationsOf(context)) {
      _pulse.forward(from: 0);
    }
    _scheduleHide(duration);
  }

  Future<void> _hide() async {
    if (_closing || !mounted) return;
    _closing = true;
    _timer?.cancel();
    _timer = null;
    if (MediaQuery.disableAnimationsOf(context)) {
      widget.onFinished();
      return;
    }
    try {
      await _enter.reverse();
    } catch (_) {
      // 控制器被提前释放时忽略
    }
    if (mounted && _closing) {
      widget.onFinished();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    widget.onDisposed();
    _enter.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final topInset = MediaQuery.paddingOf(context).top;
    final maxWidth = math.min(context.sw - 36, 360.0);

    final bg = dark ? const Color(0xF2252A28) : c.ink.withValues(alpha: 0.92);
    final border = dark ? c.rim : Colors.white.withValues(alpha: 0.14);
    final fg = dark ? c.ink : Colors.white;

    final Widget leading = switch (_tone) {
      AppToastTone.success => Icon(
        _icon ?? Icons.check_circle_rounded,
        size: 16,
        color: c.accent,
      ),
      AppToastTone.warning => Icon(
        _icon ?? Icons.info_rounded,
        size: 16,
        color: const Color(0xFFF4B860),
      ),
      AppToastTone.error => Icon(
        _icon ?? Icons.error_outline_rounded,
        size: 16,
        color: const Color(0xFFFF7A7A),
      ),
      AppToastTone.info =>
        _icon != null
            ? Icon(_icon, size: 16, color: c.accent)
            : Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                ),
              ),
    };

    final curved = MediaQuery.disableAnimationsOf(context)
        ? kAlwaysCompleteAnimation
        : _progress;

    return Positioned(
      top: topInset + 10,
      left: 18,
      right: 18,
      child: Align(
        alignment: Alignment.topCenter,
        child: Semantics(
          liveRegion: true,
          label: _message,
          child: AnimatedBuilder(
            animation: Listenable.merge([curved, _pulse]),
            builder: (_, child) {
              final pulseScale = 1.0 + math.sin(_pulse.value * math.pi) * 0.04;
              final enterScale = 0.92 + 0.08 * curved.value;
              final slideY = (1 - curved.value) * -22.0 + _dragDy;
              return Opacity(
                opacity: curved.value.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, slideY),
                  child: Transform.scale(
                    scale: enterScale * pulseScale,
                    child: child,
                  ),
                ),
              );
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (d) {
                if (d.delta.dy < 0 || _dragDy < 0) {
                  setState(() {
                    _dragDy = (_dragDy + d.delta.dy).clamp(-48.0, 0.0);
                  });
                }
              },
              onVerticalDragEnd: (d) {
                if (_dragDy < -14 || (d.primaryVelocity ?? 0) < -180) {
                  _hide();
                } else if (_dragDy != 0) {
                  setState(() => _dragDy = 0);
                }
              },
              child: Material(
                color: Colors.transparent,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? 0.42 : 0.18,
                          ),
                          blurRadius: 22,
                          offset: const Offset(0, 8),
                        ),
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? 0.20 : 0.06,
                          ),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          leading,
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _message,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: fg,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                                fontFeatures: AppText.tnum,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
