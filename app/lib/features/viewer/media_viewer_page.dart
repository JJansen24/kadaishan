import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/media_item.dart';
import '../../data/services/thumb_cache.dart';
import '../../widgets/media_thumb.dart';
import 'motion_badge.dart';
import 'preview_actions.dart';
import 'pull_to_close.dart';
import 'video_viewer_page.dart';

export 'pull_to_close.dart' show PreviewRoute;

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
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    // 第 0 帧即同步读取内存中最高清晰度缓存，翻页露头瞬间零黑闪/零转圈。
    final cached = thumbCache.getLargestBelow(widget.item.id, 1 << 30);
    if (cached != null) {
      _bytes = cached;
      _loading = false;
    }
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
  void didUpdateWidget(MediaViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _tc.value = Matrix4.identity();
      _zoomed = false;
      final cached = thumbCache.getLargestBelow(widget.item.id, 1 << 30);
      _bytes = cached;
      _loading = cached == null;
      final size = _target;
      if (size != null) _load(size);
    }
  }

  @override
  void dispose() {
    _loadGen++;
    _tc.dispose();
    _zoomCtrl.dispose();
    super.dispose();
  }

  Future<void> _load(int target) async {
    final gen = ++_loadGen;
    final item = widget.item;
    // 若内存里已有足够清晰档则直接复用，不再重复解码。
    final exact = thumbCache.getAtLeast(item.id, target);
    if (exact != null) {
      if (mounted && _bytes != exact) {
        setState(() {
          _bytes = exact;
          _loading = false;
        });
      }
      return;
    }

    final cached = thumbCache.getLargestBelow(item.id, 1 << 30);
    if (cached != null && _bytes == null && mounted) {
      setState(() {
        _bytes = cached;
        _loading = false;
      });
    }

    final data = await thumbCache.load(
      item,
      target,
      needed: () => mounted && gen == _loadGen && _target == target,
    );
    if (!mounted || gen != _loadGen || target != _target) return;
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
    final safePadding = MediaQuery.paddingOf(context);
    final rawRatio = widget.item.orientatedAspectRatio;
    final ratio = rawRatio.isFinite && rawRatio > 0 ? rawRatio : 1.0;
    final fitted = applyBoxFit(BoxFit.contain, Size(ratio, 1), screen);
    final mediaTop = (screen.height - fitted.destination.height) / 2;
    final infoTop = math.max(mediaTop, safePadding.top) + 12.0;
    final sideInset = fitted.destination.width >= 200
        ? (screen.width - fitted.destination.width) / 2
        : 0.0;
    final infoHorizontal = sideInset + 14.0;
    final showChrome = !_zoomed && _chromeVisible && !_dragging;
    return MotionPhotoView(
      fullscreen: true,
      item: widget.item,
      fit: BoxFit.contain,
      child: image,
      builder: (photo, badge) => Scaffold(
        backgroundColor: ModalRoute.of(context) is PreviewRoute
            ? Colors.transparent
            : Colors.black,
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
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: showChrome ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Container(
                    height: safePadding.bottom + 132,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x00000000),
                          Color(0x52000000),
                          Color(0xA8000000),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: infoHorizontal,
              right: infoHorizontal,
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
              bottom: safePadding.bottom + 14,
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
                            style: const TextStyle(
                              color: Colors.white,
                              fontFeatures: AppText.tnum,
                            ),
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
  bool _scrubbing = false;
  bool _paging = false;
  int? _prefetchSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaViewSize.fullscreen(context);
    if (_prefetchSize != size) {
      _prefetchSize = size;
      _prefetchNeighbors(size);
    }
  }

  @override
  void didUpdateWidget(MediaPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    final size = _prefetchSize;
    if (size != null && widget.items.length != oldWidget.items.length) {
      _prefetchNeighbors(size);
    }
  }

  /// 静默预热相邻 1 页的高清大图/视频封面到内存缓存，
  /// 保证手指滑出邻页第 1 帧就同步出清图，零白闪、零模糊跳清。
  void _prefetchNeighbors(int size) {
    final activeIndex = _index;
    for (final offset in const [-1, 1]) {
      final j = activeIndex + offset;
      if (j < 0 || j >= widget.items.length) continue;
      final item = widget.items[j];
      if (thumbCache.getAtLeast(item.id, size) != null) continue;
      unawaited(
        thumbCache.load(
          item,
          size,
          needed: () => mounted && (_index - j).abs() <= 1,
        ),
      );
    }
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      if (!_paging && mounted) setState(() => _paging = true);
    } else if (notification is ScrollEndNotification) {
      if (_paging && mounted) setState(() => _paging = false);
    }
    return false;
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: _handleScroll,
    child: PageView.builder(
      controller: _pages,
      scrollDirection: Axis.horizontal,
      itemCount: widget.items.length,
      physics: (_zoomed || _scrubbing)
          ? const NeverScrollableScrollPhysics()
          : null,
      onPageChanged: (i) {
        setState(() {
          _index = i;
          _zoomed = false;
          _scrubbing = false;
        });
        final size = _prefetchSize;
        if (size != null) _prefetchNeighbors(size);
        widget.onChanged?.call(i);
      },
      itemBuilder: (context, i) {
        final item = widget.items[i];
        final active = i == _index;
        final position = '${i + 1} / ${widget.total ?? widget.items.length}';
        if (item.isVideo) {
          // 邻页采用与 VideoViewerPage 同构的轻量封面（零位移、零播放器实例）；
          // 翻页动画完全落稳后才初始化播放器，杜绝滑页卡顿与画面跳动。
          return active
              ? VideoViewerPage(
                  key: ValueKey('v-${item.id}'),
                  item: item,
                  position: position,
                  readyToPlay: !_paging,
                  onScrubbing: (v) {
                    if (mounted && _index == i && _scrubbing != v) {
                      setState(() => _scrubbing = v);
                    }
                  },
                )
              : VideoSlidePreview(
                  key: ValueKey('vs-${item.id}'),
                  item: item,
                  position: position,
                );
        }
        return TickerMode(
          key: ValueKey('p-${item.id}'),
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
  await Navigator.of(context).push<void>(
    PreviewRoute(
      builder: (_) => item.isVideo
          ? VideoViewerPage(item: item, onDelete: onDelete, onKeep: onKeep)
          : MediaViewerPage(
              item: item,
              heroTag: heroTag,
              onDelete: onDelete,
              onKeep: onKeep,
            ),
    ),
  );
}
