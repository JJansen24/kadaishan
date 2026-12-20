import 'preview_actions.dart';

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../data/models/media_item.dart';
import '../../data/services/thumb_cache.dart';
import '../../widgets/media_thumb.dart';
import 'video_viewer_page.dart';
import 'motion_badge.dart';

/// 图片查看器 —— 全屏看大图
///
/// 设计要点：
/// - 入/出双向 Hero 转场，从卡片「长出来」
/// - 双指缩放 + 双击放大到 2.5x，拖动可平移
/// - 上滑 / 下滑关闭（符合移动端直觉）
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

  double _dragY = 0;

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

    final progress = (_dragY.abs() / 320).clamp(0.0, 1.0);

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
    final showChrome = !_zoomed && _chromeVisible && _dragY.abs() < 8;
    return MotionPhotoView(
      fullscreen: true,
      item: widget.item,
      fit: BoxFit.contain,
      child: image,
      builder: (photo, badge) => Scaffold(
        backgroundColor: Colors.black.withValues(alpha: 0.92 + 0.08 * progress),
        body: GestureDetector(
          onVerticalDragUpdate: (d) {
            if (_zoomed) return; // 放大时让位给平移
            setState(() => _dragY += d.delta.dy);
          },
          onVerticalDragEnd: (_) {
            if (_dragY.abs() > 110) {
              Navigator.of(context).maybePop();
            } else if (_dragY != 0) {
              setState(() => _dragY = 0);
            }
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: Transform.translate(
                  offset: Offset(0, _dragY),
                  child: Transform.scale(
                    scale: 1 - progress * 0.18,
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
                        child: photo,
                      ),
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
      ),
    );
  }
}

/// 仅构建相邻页面，放大后横向手势由照片接管。
class SimilarViewer extends StatefulWidget {
  const SimilarViewer({super.key, required this.items, required this.initial});
  final List<MediaItem> items;
  final int initial;
  @override
  State<SimilarViewer> createState() => _SimilarViewerState();
}

class _SimilarViewerState extends State<SimilarViewer> {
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
      onPageChanged: (i) => setState(() {
        _index = i;
        _zoomed = false;
      }),
      itemBuilder: (_, i) => TickerMode(
        enabled: i == _index,
        child: MediaViewerPage(
          item: widget.items[i],
          position: '${i + 1} / ${widget.items.length}',
          heroTag: i == _index ? 'similar-${widget.items[i].id}' : null,
          onZoom: (v) {
            if (mounted && _index == i && _zoomed != v) {
              setState(() => _zoomed = v);
            }
          },
        ),
      ),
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
