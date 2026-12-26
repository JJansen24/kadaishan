import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/models/media_item.dart';
import '../../data/services/thumb_cache.dart';
import '../../widgets/media_thumb.dart';
import 'motion_badge.dart';
import 'preview_actions.dart';
import 'pull_to_close.dart';
import 'video_viewer_page.dart';

/// 图片查看器 —— 全屏看大图
///
/// 设计要点：
/// - 入/出双向 Hero 转场，从卡片「长出来」
/// - 双指缩放 + 双击放大到 2.5x，拖动可平移
/// - 原图大小时单指下拉关闭
/// - 与缩略图不同，这里请求的是**接近屏幕原生分辨率**的图，
///   而不是原图 —— 原图 4000px 的解码会瞬间吃掉几十 MB 内存
class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.item,
    this.heroTag,
    this.onDelete,
    this.onKeep,
    this.position,
    this.onZoom,
  });

  final MediaItem item;
  final Object? heroTag;
  final VoidCallback? onDelete;
  final VoidCallback? onKeep;
  final String? position;
  final ValueChanged<bool>? onZoom;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage>
    with SingleTickerProviderStateMixin {
  late final TransformationController _tc;
  late final AnimationController _zoomCtrl;
  Animation<Matrix4>? _zoomAnim;

  Uint8List? _bytes;
  bool _loading = true;
  bool _zoomed = false;
  bool _chromeVisible = true;

  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _tc = TransformationController()..addListener(_handleTransform);
    _zoomCtrl =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          if (_zoomAnim != null) _tc.value = _zoomAnim!.value;
        });
  }

  void _handleTransform() {
    final zoomed = _tc.value.getMaxScaleOnAxis() > 1.05;
    if (zoomed != _zoomed && mounted) {
      setState(() => _zoomed = zoomed);
    }
    widget.onZoom?.call(zoomed);
  }

  void _handleSingleTap() {
    if (_zoomed) return;
    setState(() => _chromeVisible = !_chromeVisible);
  }

  int? _target;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaViewSize.fullscreen(context);
    if (size == _target) return;
    _target = size;
    _load(size);
  }

  @override
  void dispose() {
    _tc.dispose();
    _zoomCtrl.dispose();
    super.dispose();
  }

  Future<void> _load(int target) async {
    // 先用手边已有的最高档立即显示
    final cached = thumbCache.getLargestBelow(widget.item.id, 1 << 30);
    if (cached != null && mounted) {
      setState(() {
        _bytes = cached;
        _loading = false;
      });
    }

    final data = await thumbCache.load(
      widget.item,
      target,
      needed: () => mounted && _target == target,
    );
    if (!mounted || target != _target) return;
    if (data != null) {
      setState(() {
        _bytes = data;
        _loading = false;
      });
    } else if (_bytes == null) {
      setState(() => _loading = false);
    }
  }

  void _toggleZoom(TapDownDetails d) {
    final atMax = _tc.value.getMaxScaleOnAxis() > 1.2;
    final Matrix4 target;
    if (atMax) {
      target = Matrix4.identity();
    } else {
      final pos = d.localPosition;
      target = Matrix4.identity()
        ..translateByDouble(-pos.dx * 1.5, -pos.dy * 1.5, 0, 1)
        ..scaleByDouble(2.5, 2.5, 2.5, 1);
    }
    _zoomAnim = Matrix4Tween(
      begin: _tc.value,
      end: target,
    ).animate(CurvedAnimation(parent: _zoomCtrl, curve: Curves.easeOutCubic));
    _zoomCtrl.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    Widget image = _bytes != null
        ? Image.memory(
            _bytes!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          )
        : Center(
            child: _loading
                ? const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: Colors.white54,
                    ),
                  )
                : const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white38,
                    size: 40,
                  ),
          );

    if (widget.heroTag != null) {
      image = Hero(tag: widget.heroTag!, child: image);
    }

    final screen = MediaQuery.sizeOf(context);
    final asset = widget.item.asset;
    final ratio = asset.orientatedWidth > 0 && asset.orientatedHeight > 0
        ? asset.orientatedWidth / asset.orientatedHeight
        : 1.0;
    final infoTop =
        ((screen.height - screen.width / ratio) / 2).clamp(
          MediaQuery.paddingOf(context).top,
          screen.height,
        ) +
        12;
    final showChrome = !_zoomed && _chromeVisible && !_dragging;
    return MotionPhotoView(
      fullscreen: true,
      item: widget.item,
      fit: BoxFit.contain,
      child: image,
      builder: (photo, badge) => Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _handleSingleTap,
                onDoubleTapDown: _toggleZoom,
                onDoubleTap: () {},
                child: InteractiveViewer(
                  transformationController: _tc,
                  panEnabled: _zoomed,
                  minScale: 1,
                  maxScale: 4,
                  child: PullToClose(
                    enabled: !_zoomed,
                    onDragging: (value) => setState(() => _dragging = value),
                    child: photo,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 14,
              top: infoTop,
              child: IgnorePointer(
                ignoring: !showChrome,
                child: AnimatedOpacity(
                  opacity: showChrome ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Row(
                    children: [badge, const Spacer(), MediaInfo(widget.item)],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom + 14,
              child: IgnorePointer(
                ignoring: !showChrome,
                child: AnimatedOpacity(
                  opacity: showChrome ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Column(
                    children: [
                      if (widget.position != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            widget.position!,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      PreviewActions(
                        item: widget.item,
                        onDelete: widget.onDelete,
                        onKeep: widget.onKeep,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SimilarViewer extends MediaPager {
  const SimilarViewer({super.key, required super.items, required super.initial})
    : super(heroPrefix: 'similar');
}

/// 按列表当前筛选顺序浏览，放大后横向手势由照片接管。
class MediaPager extends StatefulWidget {
  const MediaPager({
    super.key,
    required this.items,
    required this.initial,
    required this.heroPrefix,
    this.total,
    this.onChanged,
  });
  final List<MediaItem> items;
  final int initial;
  final String heroPrefix;
  final int? total;
  final ValueChanged<int>? onChanged;
  @override
  State<MediaPager> createState() => _MediaPagerState();
}

class _MediaPagerState extends State<MediaPager> {
  late int _index = widget.initial;
  late final _pages = PageController(initialPage: _index);
  bool _zoomed = false;
  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: PageView.builder(
      controller: _pages,
      scrollDirection: Axis.horizontal,
      itemCount: widget.items.length,
      physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
      onPageChanged: (i) {
        setState(() {
          _index = i;
          _zoomed = false;
        });
        widget.onChanged?.call(i);
      },
      itemBuilder: (context, i) {
        final item = widget.items[i];
        final active = i == _index;
        final position = '${i + 1} / ${widget.total ?? widget.items.length}';
        if (item.isVideo) {
          // 邻页只显示封面，滑出当前页即释放播放器，避免相邻视频同时出声。
          return active
              ? VideoViewerPage(item: item, position: position)
              : MediaThumb(
                  item: item,
                  size: MediaViewSize.fullscreen(context),
                  fit: BoxFit.contain,
                  showVideoBadge: false,
                );
        }
        return TickerMode(
          enabled: active,
          child: MediaViewerPage(
            item: item,
            position: position,
            heroTag: active ? '${widget.heroPrefix}-${item.id}' : null,
            onZoom: (v) {
              if (mounted && _index == i && _zoomed != v) {
                setState(() => _zoomed = v);
              }
            },
          ),
        );
      },
    ),
  );
}

/// 打开查看器。任何列表里点图片都走这里，保证交互一致。
Future<void> openMediaViewer(
  BuildContext context,
  MediaItem item, {
  Object? heroTag,
  VoidCallback? onDelete,
  VoidCallback? onKeep,
}) async {
  if (item.isVideo) {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            VideoViewerPage(item: item, onDelete: onDelete, onKeep: onKeep),
      ),
    );
    return;
  }
  await Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => MediaViewerPage(
        item: item,
        heroTag: heroTag,
        onDelete: onDelete,
        onKeep: onKeep,
      ),
      transitionsBuilder: (_, anim, _, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: child,
        );
      },
    ),
  );
}
