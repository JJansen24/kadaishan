import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/user_preferences.dart';
import '../../data/models/media_item.dart';

/// 保持静态照片、缩放和上层操作栏原位，首帧到达后才覆盖动态画面。
class MotionPhotoView extends StatefulWidget {
  const MotionPhotoView({
    super.key,
    required this.item,
    required this.child,
    required this.builder,
    this.fit = BoxFit.cover,
    this.fullscreen = false,
  });

  final MediaItem item;
  final Widget child;
  final BoxFit fit;
  final bool fullscreen;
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
  Size? _frame;
  bool _held = false;
  int? _texture;
  int? _token;
  Timer? _timeout;
  Timer? _autoplay;
  bool _foreground = true;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    if (!_visible) _stop(rebuild: false);
    _scheduleAutoplay();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _stop();
  }

  @override
  void didUpdateWidget(MotionPhotoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.sizeBytes != widget.item.sizeBytes ||
        oldWidget.item.asset.modifiedDateSecond !=
            widget.item.asset.modifiedDateSecond) {
      _stop(rebuild: false);
      _check();
    }
  }

  Future<void> _check() async {
    final run = ++_run;
    final m = widget.item;
    final key = '${m.id}:${m.asset.modifiedDateSecond}:${m.sizeBytes}';
    _started = false;
    _available = false;
    if (m.isVideo) return;
    if (_cache.containsKey(key)) {
      _available = _cache[key]!;
      _scheduleAutoplay();
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (!mounted || run != _run) return;
    try {
      final found = await _channel.invokeMethod<bool>('probe', m.id);
      if (found == null) return;
      if (_cache.length >= 256) _cache.remove(_cache.keys.first);
      _cache[key] = found;
      if (!mounted || run != _run || !found) return;
      setState(() => _available = true);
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
        !_visible ||
        !_foreground ||
        !_available ||
        _started ||
        _autoplay != null ||
        !Preference.motionAutoplay.read(context)) {
      return;
    }
    _autoplay = Timer(
      const Duration(milliseconds: 300),
      () => _play(held: false),
    );
  }

  Future<void> _play({required bool held}) async {
    _autoplay?.cancel();
    _autoplay = null;
    if (!_available || !_visible || !_foreground) return;
    _started = true;
    if (_token != null && !held) {
      _stop();
      return;
    }
    _active?._stop();
    _active = this;
    _held = held;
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
    _token = null;
    _texture = null;
    _frame = null;
    _held = false;
    if (_active == this) {
      _active = null;
      _live.setMethodCallHandler(null);
    }
    unawaited(
      _live.invokeMethod<void>('stop', token).catchError((Object _) {}),
    );
    if (rebuild && mounted) {
      setState(() {});
      if (failed) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('无法播放这张照片的实况片段')));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop(rebuild: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item;
    final frame = _frame;
    final playing = frame != null && _texture != null;
    final photo = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: _available ? (_) => _play(held: true) : null,
      onLongPressEnd: _available ? (_) => _releaseHold() : null,
      onLongPressCancel: _available ? _releaseHold : null,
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
                      ? Texture(textureId: _texture!)
                      : FittedBox(
                          fit: BoxFit.cover,
                          clipBehavior: Clip.hardEdge,
                          child: SizedBox.fromSize(
                            size: frame,
                            child: Texture(textureId: _texture!),
                          ),
                        ),
                ),
              ),
            ),
        ],
      ),
    );
    final badge = !_available
        ? const SizedBox.shrink()
        : Semantics(
            button: true,
            label: _token == null ? '播放实况照片' : '停止播放实况',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _play(held: false),
              onLongPressStart: (_) => _play(held: true),
              onLongPressEnd: (_) => _releaseHold(),
              onLongPressCancel: _releaseHold,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      playing
                          ? Icons.motion_photos_on_rounded
                          : Icons.motion_photos_on_outlined,
                      size: 18,
                      color: const Color(0xffffd76c),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '实况',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: playing ? const Color(0xffffd76c) : Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
    return widget.builder(photo, badge);
  }
}
