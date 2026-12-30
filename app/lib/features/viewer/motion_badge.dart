import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_haptics.dart';
import '../../core/user_preferences.dart';
import '../../data/models/media_item.dart';
import '../../widgets/app_toast.dart';

/// 实况长按触发时长（220ms，对标系统相册 Live Photo 手感，避免默认 500ms 迟滞感）。
const Duration kMotionLongPressDuration = Duration(milliseconds: 220);

/// 保持静态照片、缩放和上层操作栏原位，首帧到达后才覆盖动态画面。
class MotionPhotoView extends StatefulWidget {
  const MotionPhotoView({
    super.key,
    required this.item,
    required this.child,
    required this.builder,
    this.fit = BoxFit.cover,
    this.fullscreen = false,
    this.paging = false,
  });

  final MediaItem item;
  final Widget child;
  final BoxFit fit;
  final bool fullscreen;
  final bool paging;
  final Widget Function(Widget photo, Widget badge) builder;

  @override
  State<MotionPhotoView> createState() => _MotionPhotoViewState();
}

class _MotionPhotoViewState extends State<MotionPhotoView>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('cn.fanpian/motion');
  static const _live = MethodChannel('cn.fanpian/live');
  static final _cache = <String, bool>{};
  static int _serial = 0;
  static _MotionPhotoViewState? _active;

  int _run = 0;
  bool _available = false;
  bool _visible = false;
  bool _warmed = false;
  Size? _frame;
  bool _held = false;
  int? _texture;
  int? _token;
  Timer? _timeout;
  Timer? _autoplay;
  Timer? _settle;
  bool _checked = false;
  bool _frozen = false;
  bool get _ready =>
      _visible && _foreground && !widget.paging && _settle == null;
  bool _foreground = true;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (!_visible) {
      _stop(rebuild: false);
      _cool();
    } else {
      _prepareVisible();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _stop();
      _cool();
    } else {
      _prepareVisible();
    }
  }

  @override
  void didUpdateWidget(MotionPhotoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.sizeBytes != widget.item.sizeBytes ||
        oldWidget.item.asset.modifiedDateSecond !=
            widget.item.asset.modifiedDateSecond) {
      _stop(rebuild: false);
      _cool(oldWidget.item.id);
      _run++;
      _checked = _available = _started = false;
    }
    if (widget.paging != oldWidget.paging) {
      _settle?.cancel();
      _settle = null;
      if (widget.paging) {
        _autoplay?.cancel();
        _autoplay = null;
        if (_token != null) {
          if (_frame != null && _texture != null) {
            _freeze(true);
          } else {
            // 首帧尚未到达，避免滑到一半突然把静图换成视频。
            _stop(rebuild: false);
            _started = false;
          }
        }
      } else {
        // 连续翻页不为途经的图片反复创建解码器。取消翻页则复用原纹理。
        _settle = Timer(Duration(milliseconds: _frozen ? 0 : 85), () {
          _settle = null;
          if (mounted) _prepareVisible();
        });
      }
    }
    _prepareVisible();
  }

  void _freeze(bool frozen) {
    final token = _token;
    if (token == null || frozen == _frozen) return;
    _frozen = frozen;
    unawaited(
      _live
          .invokeMethod<void>(frozen ? 'freeze' : 'resume', token)
          .catchError((_) {}),
    );
  }

  void _prepareVisible() {
    if (!_ready) return;
    if (!_checked) {
      _checked = true;
      _check();
      return;
    }
    if (!_available) return;
    if (_frozen) _freeze(false);
    if (widget.fullscreen) _warm();
    _scheduleAutoplay();
  }

  void _warm({bool touch = false}) {
    // 原生端会回收闲置会话，触摸时幂等确认，已存在的播放器只续期。
    if (!_available || !_ready || _token != null || (_warmed && !touch)) return;
    _warmed = true;
    unawaited(
      _channel.invokeMethod<void>('warm', widget.item.id).catchError((_) {}),
    );
  }

  void _cool([String? id]) {
    if (!_warmed) return;
    _warmed = false;
    unawaited(
      _channel
          .invokeMethod<void>('cool', id ?? widget.item.id)
          .catchError((_) {}),
    );
  }

  Future<void> _check() async {
    final run = ++_run;
    final m = widget.item;
    final key = '${m.id}:${m.asset.modifiedDateSecond}:${m.sizeBytes}';
    _started = false;
    _available = false;
    _warmed = false;
    if (m.isVideo || m.isGif) return;
    if (_cache.containsKey(key)) {
      _available = _cache[key]!;
      if (_available && widget.fullscreen && _visible && _foreground) {
        _warm();
      }
      _scheduleAutoplay();
      return;
    }
    // 全屏预览立即探测，避免点开大图立刻长按时还在空等 200ms；
    // 卡片堆叠页保留短暂防抖，快速连滑时不浪费 IO。
    if (!widget.fullscreen) {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted || run != _run) return;
    }
    try {
      final found = await _channel.invokeMethod<bool>('probe', m.id);
      if (found == null) return;
      if (_cache.length >= 256) _cache.remove(_cache.keys.first);
      _cache[key] = found;
      if (!mounted || run != _run || !found) return;
      setState(() => _available = true);
      if (widget.fullscreen && _visible && _foreground) _warm();
      _scheduleAutoplay();
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  // 仅在大图停稳后播放一次。预加载、返回卡片和长按松手都不触发重播。
  void _scheduleAutoplay() {
    if (!widget.fullscreen ||
        !_ready ||
        !_available ||
        _started ||
        _autoplay != null ||
        !Preference.motionAutoplay.read(context)) {
      return;
    }
    _autoplay = Timer(
      const Duration(milliseconds: 220),
      () => _play(held: false),
    );
  }

  Future<void> _play({required bool held}) async {
    _autoplay?.cancel();
    _autoplay = null;
    if (!_available || !_ready) return;
    _started = true;
    if (_token != null && !held) {
      _stop();
      return;
    }
    if (held) {
      AppHaptics.motionHold(context);
    }
    _active?._stop();
    _active = this;
    _held = held;
    _warmed = true;
    final token = ++_serial;
    setState(() => _token = token);
    _live.setMethodCallHandler((call) async {
      final event = (call.arguments as List).cast<int>();
      if (event.first != token || _token != token) return;
      if (call.method == 'frame') {
        _timeout?.cancel();
        final w = event[1].toDouble(), h = event[2].toDouble();
        final portrait =
            widget.item.asset.orientatedWidth <
            widget.item.asset.orientatedHeight;
        // 有些设备报告编码尺寸，实际纹理已按拍摄方向旋转。
        setState(() => _frame = portrait == (w < h) ? Size(w, h) : Size(h, w));
      } else {
        _stop(failed: call.method == 'failed');
      }
    });
    _timeout = Timer(const Duration(seconds: 6), () => _stop(failed: true));
    try {
      final texture = await _live.invokeMethod<int>('play', {
        'id': widget.item.id,
        'token': token,
        'sound': Preference.motionSound.read(context),
      });
      if (_token != token) return;
      if (texture == null) {
        _stop(failed: true);
        return;
      }
      setState(() => _texture = texture);
    } on Exception {
      if (_token == token) _stop(failed: true);
    }
  }

  void _releaseHold() {
    if (_held) _stop();
  }

  void _stop({bool rebuild = true, bool failed = false}) {
    _autoplay?.cancel();
    _autoplay = null;
    final token = _token;
    if (token == null) return;
    _timeout?.cancel();
    final discard = _frozen || widget.paging;
    if (discard) _warmed = false;
    _frozen = false;
    _token = null;
    _texture = null;
    _frame = null;
    _held = false;
    if (failed) _warmed = false;
    if (_active == this) {
      _active = null;
      _live.setMethodCallHandler(null);
    }
    unawaited(
      _live
          .invokeMethod<void>(discard ? 'discard' : 'stop', token)
          .catchError((Object _) {}),
    );
    if (rebuild && mounted) {
      setState(() {});
      if (failed) {
        showAppToast(context, '无法播放这张照片的实况片段', tone: AppToastTone.error);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settle?.cancel();
    _stop(rebuild: false);
    _cool();
    super.dispose();
  }

  Map<Type, GestureRecognizerFactory> _longPressGestures({
    bool includeTap = false,
  }) {
    if (!_available) return const {};
    return <Type, GestureRecognizerFactory>{
      LongPressGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              duration: kMotionLongPressDuration,
              debugOwner: this,
            ),
            (instance) {
              // 手指按下第 0ms 即静默预热解码器，按满 220ms 瞬间开动。
              instance.onLongPressDown = (_) {
                if (_autoplay == null) _warm(touch: true);
              };
              instance.onLongPressStart = (_) => _play(held: true);
              instance.onLongPressEnd = (_) => _releaseHold();
              instance.onLongPressCancel = _releaseHold;
            },
          ),
      if (includeTap)
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              () => TapGestureRecognizer(debugOwner: this),
              (instance) {
                instance.onTap = () => _play(held: false);
              },
            ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item;
    if (m.isGif) {
      return widget.builder(
        widget.child,
        const DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black45,
            borderRadius: BorderRadius.all(Radius.circular(20)),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: Text(
              'GIF',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 12,
                letterSpacing: .6,
              ),
            ),
          ),
        ),
      );
    }
    final frame = _frame;
    final playing = frame != null && _texture != null;
    final photo = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: _longPressGestures(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (playing)
            IgnorePointer(
              child: FittedBox(
                fit: widget.fit,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: m.asset.orientatedWidth.clamp(1, 100000).toDouble(),
                  height: m.asset.orientatedHeight.clamp(1, 100000).toDouble(),
                  // 拍摄时防抖裁剪可能改变宽高比，保持原图边界且不拉伸。
                  child: frame.isEmpty
                      ? Texture(textureId: _texture!, freeze: widget.paging)
                      : FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox.fromSize(
                            size: frame,
                            child: Texture(
                              textureId: _texture!,
                              freeze: widget.paging,
                            ),
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
    return widget.builder(
      photo,
      _available
          ? TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              builder: (_, alpha, child) =>
                  Opacity(opacity: alpha, child: child),
              child: _badge(context, playing),
            )
          : const SizedBox.shrink(),
    );
  }

  Future<void> _toggleSound(UserPreferences prefs) async {
    final enabled = !prefs.get(Preference.motionSound);
    final saved = prefs.set(Preference.motionSound, enabled);
    final token = _token;
    if (token != null) {
      try {
        await _live.invokeMethod<void>('volume', {
          'token': token,
          'sound': enabled,
        });
      } on PlatformException {
        // 旧会话可能已结束。下次起播仍使用新的设置。
      } on MissingPluginException {
        // 非 Android 平台没有原生播放器。
      }
    }
    await saved;
  }

  Widget _badge(BuildContext context, bool playing) {
    final prefs = context
        .dependOnInheritedWidgetOfExactType<PreferenceScope>()
        ?.notifier;
    final sound = prefs?.get(Preference.motionSound) ?? true;
    return Material(
      color: Colors.black45,
      shape: const StadiumBorder(side: BorderSide(color: Colors.white12)),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: true,
            label: _token == null ? '播放实况照片' : '停止播放实况',
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: _longPressGestures(includeTap: true),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 9, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CustomPaint(
                      size: const Size.square(16),
                      painter: _LiveMark(playing),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      '实况',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (prefs != null) ...[
            const SizedBox(
              width: 1,
              height: 14,
              child: ColoredBox(color: Colors.white30),
            ),
            Semantics(
              button: true,
              label: sound ? '关闭实况声音' : '开启实况声音',
              child: InkWell(
                onTap: () => _toggleSound(prefs),
                child: SizedBox(
                  width: 35,
                  height: 30,
                  child: Icon(
                    sound ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                    size: 17,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 外圈点阵固定在本地坐标，播放时只改变圆心，避免标记跟着纹理反复重绘。
class _LiveMark extends CustomPainter {
  const _LiveMark(this.playing);
  final bool playing;
  static final _dots = List.generate(
    24,
    (i) => const Offset(8, 8) + Offset.fromDirection(i * math.pi / 12, 7.25),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final paint = Paint()..color = Colors.white;
    for (final point in _dots) {
      canvas.drawCircle(point, .55, paint);
    }
    canvas.drawCircle(
      center,
      4.9,
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15,
    );
    if (playing) paint.style = PaintingStyle.fill;
    canvas.drawCircle(center, playing ? 3.1 : 2, paint);
  }

  @override
  bool shouldRepaint(_LiveMark oldDelegate) => oldDelegate.playing != playing;
}
