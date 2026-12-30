import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/services/thumb_cache.dart';

typedef _Palette = (Color, Color);

// 使用前景已解码的 MemoryImage，只回读 12 × 16 像素。按上下半区取色，
// 稍微提高有颜色的像素权重，避免大面积天空或白边盖过主体。
Future<_Palette?> _sample(Uint8List bytes) async {
  final stream = MemoryImage(bytes).resolve(ImageConfiguration.empty);
  final ready = Completer<ImageInfo?>();
  final listener = ImageStreamListener(
    (info, _) {
      if (ready.isCompleted) {
        info.dispose();
      } else {
        ready.complete(info);
      }
    },
    onError: (_, _) {
      if (!ready.isCompleted) ready.complete(null);
    },
  );
  stream.addListener(listener);
  final info = await ready.future;
  stream.removeListener(listener);
  if (info == null) return null;
  try {
    final image = info.image;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const Rect.fromLTWH(0, 0, 12, 16),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    try {
      final small = await picture.toImage(12, 16);
      try {
        final data = await small.toByteData();
        if (data == null) return null;
        Color average(int start) {
          var r = 0, g = 0, b = 0, total = 0;
          for (var i = start; i < start + 12 * 8 * 4; i += 4) {
            final red = data.getUint8(i),
                green = data.getUint8(i + 1),
                blue = data.getUint8(i + 2);
            final w =
                48 +
                (red - green).abs() +
                (green - blue).abs() +
                (blue - red).abs();
            r += red * w;
            g += green * w;
            b += blue * w;
            total += w;
          }
          return Color.fromARGB(255, r ~/ total, g ~/ total, b ~/ total);
        }

        return (average(0), average(12 * 8 * 4));
      } finally {
        small.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    info.dispose();
  }
}

class PhotoBackdrop extends StatefulWidget {
  const PhotoBackdrop({
    super.key,
    required this.current,
    required this.next,
    required this.progress,
  });
  final MediaItem current;
  final MediaItem? next;
  final ValueListenable<(String?, double)> progress;

  @override
  State<PhotoBackdrop> createState() => _PhotoBackdropState();
}

class _PhotoBackdropState extends State<PhotoBackdrop>
    with SingleTickerProviderStateMixin {
  final _colors = <String, _Palette>{};
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  bool _enabled = true;
  _Palette? _from, _current, _next;
  bool _sampling = false, _reduced = false;
  int _width = 0;
  double _travel = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.highContrastOf(context);
    _width = DeviceProfile.cardThumb(context.sw);
    _reduced = MediaQuery.disableAnimationsOf(context);
    _request();
  }

  @override
  void didUpdateWidget(PhotoBackdrop old) {
    super.didUpdateWidget(old);
    if (old.current.id != widget.current.id ||
        old.next?.id != widget.next?.id) {
      if (old.current.id != widget.current.id) {
        _from = _visible();
        _travel = 0;
        _current = _colors[widget.current.id];
        _fade.value = 1;
        if (!_reduced && _current != null && _from != _current) {
          _fade.forward(from: 0);
        }
      }
      _next = _colors[widget.next?.id];
      _request();
    }
  }

  // 取色串行进行。快速连续划动只补当前和下一张，不积压旧请求。
  Future<void> _request() async {
    if (_sampling || !_enabled) return;
    _sampling = true;
    try {
      while (mounted && _enabled) {
        final item = _current == null
            ? widget.current
            : (!_reduced && _next == null ? widget.next : null);
        if (item == null) break;
        bool needed() =>
            mounted &&
            _enabled &&
            (item.id == widget.current.id || item.id == widget.next?.id);
        _Palette? palette;
        try {
          final bytes = await thumbCache.load(item, _width, needed: needed);
          if (!needed()) continue;
          if (bytes != null) palette = await _sample(bytes);
        } catch (_) {
          /* 取色失败不影响卡片 */
        }
        if (!mounted) return;
        palette ??= (const Color(0xff868686), const Color(0xff868686));
        if (_colors.length >= 24) _colors.remove(_colors.keys.first);
        _colors[item.id] = palette;
        if (!needed()) continue;
        setState(() {
          if (widget.current.id == item.id) {
            _current = palette;
            if (!_reduced) _fade.forward(from: 0);
          } else {
            _next = palette;
          }
        });
      }
    } finally {
      _sampling = false;
    }
  }

  _Palette? _visible() {
    final base = _current ?? _from;
    if (base == null) return null;
    final t = Curves.easeOut.transform(_fade.value);
    Color mix(Color? a, Color b, Color? c) =>
        Color.lerp(Color.lerp(a, b, t), c ?? b, _travel)!;
    return (
      mix(_from?.$1, base.$1, _next?.$1),
      mix(_from?.$2, base.$2, _next?.$2),
    );
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    if (MediaQuery.highContrastOf(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([widget.progress, _fade]),
        builder: (_, _) {
          final value = widget.progress.value;
          _travel = !_reduced && value.$1 == widget.current.id
              ? value.$2.clamp(0.0, 1.0)
              : 0;
          final colors = _visible();
          if (colors == null) return const SizedBox.shrink();
          // 头部和导航边缘回到纸色，纯黑模式只在照片周围留微光。
          final strength =
              (dark ? .145 : .23) * (_from == null ? _fade.value : 1);
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  colors.$1.withValues(alpha: 0),
                  colors.$1.withValues(alpha: strength),
                  colors.$2.withValues(alpha: strength),
                  colors.$2.withValues(alpha: 0),
                ],
                stops: const [0, .34, .68, 1],
              ),
            ),
          );
        },
      ),
    );
  }
}
