import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/models/media_item.dart';

/// Only the current card or settled viewer requests the animated original.
/// Keep the existing poster until Flutter has decoded the first frame.
class GifPhoto extends StatefulWidget {
  const GifPhoto({
    super.key,
    required this.item,
    required this.fit,
    required this.poster,
    this.paging = false,
  });
  final MediaItem item;
  final BoxFit fit;
  final Widget poster;
  final bool paging;

  @override
  State<GifPhoto> createState() => _GifPhotoState();
}

class _GifPhotoState extends State<GifPhoto> with WidgetsBindingObserver {
  File? _file;
  Timer? _timer;
  bool _visible = false, _foreground = true;
  int _run = 0;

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
    _schedule();
  }

  @override
  void didUpdateWidget(GifPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.asset.modifiedDateSecond !=
            widget.item.asset.modifiedDateSecond) {
      _file = null;
      _schedule();
    } else if (oldWidget.paging != widget.paging) {
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _foreground = state == AppLifecycleState.resumed);
    _schedule();
  }

  void _schedule() {
    final generation = ++_run;
    _timer?.cancel();
    if (!_foreground || !_visible || widget.paging || _file != null) return;
    _timer = Timer(const Duration(milliseconds: 95), () async {
      try {
        final file = await widget.item.asset.file;
        if (mounted && generation == _run && file != null) {
          setState(() => _file = file);
        }
      } catch (_) {
        // 权限变化、损坏或仅云端可用的动图保留原有封面。
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file == null || !_foreground || !_visible) return widget.poster;
    final w = widget.item.width, h = widget.item.height;
    final limit = math.min(
      1440,
      (MediaQuery.sizeOf(context).shortestSide *
              MediaQuery.devicePixelRatioOf(context))
          .ceil(),
    );
    return TickerMode(
      enabled: !widget.paging,
      child: RepaintBoundary(
        child: Image.file(
          file,
          fit: widget.fit,
          filterQuality: FilterQuality.medium,
          cacheWidth: w >= h && w > limit ? limit : null,
          cacheHeight: h > w && h > limit ? limit : null,
          frameBuilder: (_, image, frame, _) =>
              frame == null ? widget.poster : image,
          errorBuilder: (_, _, _) => widget.poster,
        ),
      ),
    );
  }
}
