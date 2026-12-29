import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../widgets/gif_photo.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/media_item.dart';
import '../../data/repositories/trash_bin.dart';
import '../../data/services/thumb_cache.dart';
import '../../widgets/media_thumb.dart';
import '../../widgets/preview_anchor.dart';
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
    this.showBottomBar = true,
    this.paging = false,
    this.onChromeVisible,
  });

  final MediaItem item;
  final Object? heroTag;
  final VoidCallback? onDelete;
  final VoidCallback? onKeep;
  final String? position;
  final ValueChanged<bool>? onZoom;

  /// 是否由本页自行渲染底部操作栏。在 [MediaPager] 中置 false，改由外层固定不动。
  final bool showBottomBar;
  final bool paging;

  /// 通知外层分页器同步显隐固定底部操作栏（单击隐藏、放大或下拉退出时）。
  final ValueChanged<bool>? onChromeVisible;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage>
    with SingleTickerProviderStateMixin {
  late final TransformationController _tc;
  late final AnimationController _zoomCtrl;
  Animation<Matrix4>? _zoomAnim;

  Uint8List? _bytes;
  Uint8List? _underlay, _pendingDetail;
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

  bool _lastNotifiedChrome = true;

  void _syncChromeVisible() {
    final visible = !_zoomed && _chromeVisible && !_dragging;
    if (visible != _lastNotifiedChrome) {
      _lastNotifiedChrome = visible;
      widget.onChromeVisible?.call(visible);
    }
  }

  void _handleTransform() {
    final zoomed = _tc.value.getMaxScaleOnAxis() > 1.05;
    if (zoomed != _zoomed && mounted) {
      setState(() => _zoomed = zoomed);
      _syncChromeVisible();
    }
    widget.onZoom?.call(zoomed);
  }

  void _handleSingleTap() {
    if (_zoomed) return;
    setState(() => _chromeVisible = !_chromeVisible);
    _syncChromeVisible();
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
      _zoomCtrl.stop();
      _zoomAnim = null;
      _underlay = _pendingDetail = null;
      _tc.value = Matrix4.identity();
      _zoomed = false;
      final cached = thumbCache.getLargestBelow(widget.item.id, 1 << 30);
      _bytes = cached;
      _loading = cached == null;
      final size = _target;
      if (size != null) _load(size);
    } else if (!widget.paging && oldWidget.paging) {
      _showPendingDetail();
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
    _pendingDetail = null;
    final item = widget.item;
    // 若内存里已有足够清晰档则直接复用，不再重复解码。
    if (thumbCache.getAtLeast(item.id, target) != null) {
      final best = thumbCache.getLargestBelow(item.id, 1 << 30)!;
      if (_bytes != best) _present(best);
      return;
    }

    final data = await thumbCache.load(
      item,
      target,
      needed: () => mounted && gen == _loadGen && _target == target,
    );
    if (!mounted || gen != _loadGen || target != _target) return;
    if (data != null) {
      setState(() => _present(data));
    } else if (_bytes == null) {
      setState(() => _loading = false);
    }
  }

  void _present(Uint8List data) {
    _loading = false;
    if (_bytes == data) return;
    // 首屏没有底图时优先显示；已有图时避免在滑动中途切换解码帧。
    if (_bytes != null && (widget.paging || _dragging)) {
      _pendingDetail = data;
      return;
    }
    _underlay = _bytes;
    _bytes = data;
    _pendingDetail = null;
  }

  void _showPendingDetail() {
    final data = _pendingDetail;
    if (data != null && !_dragging && !widget.paging) _present(data);
  }

  Widget _picture(Uint8List data) {
    final previous = _underlay;
    final base = previous == null
        ? null
        : Image.memory(
            previous,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
          );
    return Image.memory(
      data,
      key: ValueKey(widget.item.id),
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) =>
          base ??
          const Center(
            child: Icon(
              Icons.broken_image_outlined,
              color: Colors.white38,
              size: 40,
            ),
          ),
      frameBuilder: base == null
          ? null
          : (context, image, frame, _) {
              if (frame == null) return base;
              return TweenAnimationBuilder<double>(
                key: ObjectKey(data),
                tween: Tween(begin: 0, end: 1),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 135),
                curve: Curves.easeOut,
                onEnd: () {
                  if (mounted && _bytes == data) {
                    setState(() => _underlay = null);
                  }
                },
                child: image,
                builder: (_, alpha, child) => Stack(
                  fit: StackFit.expand,
                  children: [
                    base,
                    Opacity(opacity: alpha, child: child),
                  ],
                ),
              );
            },
    );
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
    if (MediaQuery.disableAnimationsOf(context)) {
      _zoomCtrl.stop();
      _tc.value = target;
      return;
    }
    _zoomAnim = Matrix4Tween(
      begin: _tc.value,
      end: target,
    ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(_zoomCtrl);
    _zoomCtrl.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    Widget image = _bytes != null
        ? _picture(_bytes!)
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

    if (widget.item.isGif) {
      image = GifPhoto(
        key: ValueKey(widget.item.id),
        item: widget.item,
        fit: BoxFit.contain,
        paging: widget.paging || _dragging,
        poster: image,
      );
    }

    // 只切换 Hero 的参与状态，避免落页时重新挂载图片。下拉由路由独立接管。
    image = HeroMode(
      enabled: widget.heroTag != null && !_dragging,
      child: Hero(tag: widget.heroTag ?? widget.item.id, child: image),
    );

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
      paging: widget.paging,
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
                  onInteractionStart: (_) => _zoomCtrl.stop(),
                  panEnabled: _zoomed,
                  minScale: 1,
                  maxScale: 4,
                  child: PullToClose(
                    tag: widget.heroTag,
                    ratio: ratio,
                    enabled: !_zoomed,
                    onDragging: (value) {
                      setState(() {
                        _dragging = value;
                        if (!value) _showPendingDetail();
                      });
                      _syncChromeVisible();
                    },
                    child: photo,
                  ),
                ),
              ),
            ),
            if (widget.showBottomBar)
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
                    // 实况标识异步出现，不能改变右侧日期的纵向位置或可用宽度。
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 2,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: FittedBox(fit: BoxFit.scaleDown, child: badge),
                        ),
                      ),
                      Expanded(
                        flex: 3,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: MediaInfo(widget.item),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.showBottomBar)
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
    this.trashSource,
    this.trashReasons,
    this.total,
    this.onChanged,
  });
  final List<MediaItem> items;
  final int initial;
  final String heroPrefix;
  final String? trashSource;
  final Map<String, String>? trashReasons;
  final int? total;
  final ValueChanged<int>? onChanged;
  @override
  State<MediaPager> createState() => _MediaPagerState();
}

class _MediaPagerState extends State<MediaPager> {
  final _trashBatch = TrashBin.newBatch();
  late int _index = widget.initial;
  late final _pages = PageController(initialPage: _index);
  bool _zoomed = false;
  bool _scrubbing = false;
  bool _paging = false;
  int? _pendingIndex;
  String? _undoId;
  Timer? _undoTimer;
  bool _undoing = false;
  bool _chromeVisible = true;
  bool _videoHasTransport = false;
  bool _scrubPreviewing = false;
  VoidCallback? _pauseActiveVideo;
  int? _prefetchSize;
  int _direction = 1;
  Timer? _decodeTimer;
  int _generation = 0;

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

  // 两侧共用字节缓存，只在停稳后为预计下一张预解码，绝不启动邻页播放器。
  void _prefetchNeighbors(int size) {
    _decodeTimer?.cancel();
    final generation = ++_generation;
    final first = _index + _direction;
    final ahead = first >= 0 && first < widget.items.length
        ? first
        : _index - _direction;
    for (final j in [ahead, 2 * _index - ahead]) {
      if (j < 0 || j >= widget.items.length) continue;
      final item = widget.items[j];
      final bytes = thumbCache.load(
        item,
        size,
        needed: () =>
            mounted &&
            (_index - j).abs() <= 1 &&
            j < widget.items.length &&
            widget.items[j].id == item.id,
      );
      if (j != ahead) continue;
      _decodeTimer = Timer(const Duration(milliseconds: 110), () async {
        final data = await bytes;
        if (!mounted ||
            generation != _generation ||
            _paging ||
            _zoomed ||
            _scrubbing ||
            data == null ||
            ModalRoute.isCurrentOf(context) == false ||
            j >= widget.items.length ||
            widget.items[j].id != item.id) {
          return;
        }
        await precacheImage(MemoryImage(data), context, onError: (_, _) {});
      });
    }
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      if (!_paging && mounted) {
        _decodeTimer?.cancel();
        _generation++;
        setState(() => _paging = true);
      }
    } else if (notification is ScrollEndNotification) {
      if (!_paging || !mounted) return false;
      final next = _pendingIndex ?? _index;
      final changed = next != _index && next < widget.items.length;
      setState(() {
        _paging = false;
        _pendingIndex = null;
        if (!changed) return;
        _direction = next > _index ? 1 : -1;
        _index = next;
        _zoomed = _scrubbing = _videoHasTransport = _scrubPreviewing = false;
        _chromeVisible = true;
        _pauseActiveVideo = null;
      });
      final size = _prefetchSize;
      if (size != null) _prefetchNeighbors(size);
      if (changed) {
        widget.onChanged?.call(next);
        // 翻到别的照片时，只在需要时滚动来源列表，让当前缩略图留在可见范围内。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _index != next || next >= widget.items.length) return;
          final target = PreviewAnchor.find(
            '${widget.heroPrefix}-${widget.items[next].id}',
          );
          if (target != null &&
              target.visibleTarget(Offset.zero & MediaQuery.sizeOf(context)) ==
                  null) {
            target.showOnScreen();
          }
        });
      }
    }
    return false;
  }

  void _afterTrash(MediaItem item, bool restored, PreviewLibrary library) {
    if (!mounted) return;
    if (restored) {
      setState(() {
        if (_undoId == item.id) {
          _undoTimer?.cancel();
          _undoId = null;
        }
      });
      return;
    }
    final items = widget.items;
    final from = _index;
    if (from >= items.length || items[from].id != item.id || _paging) return;
    final bin = library.trash;
    var next = from + 1;
    while (next < items.length && bin.contains(items[next].id)) {
      next++;
    }
    if (next == items.length) {
      next = from - 1;
      while (next >= 0 && bin.contains(items[next].id)) {
        next--;
      }
    }
    if (next < 0) {
      Navigator.pop(context);
      return;
    }
    _undoTimer?.cancel();
    setState(() => _undoId = item.id);
    _undoTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _undoId = null);
    });
    _pauseActiveVideo?.call();
    _goTo(next);
  }

  void _goTo(int index) {
    if (!_pages.hasClients || index == _index) return;
    if ((index - _index).abs() > 1 || MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(
        index,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _undo() async {
    final id = _undoId;
    if (_undoing || id == null || _paging) return;
    final library = context.getInheritedWidgetOfExactType<PreviewLibrary>();
    if (library == null) return;
    _undoing = true;
    try {
      await library.trash.restore(id);
      library.changed();
      if (!mounted || id != _undoId) return;
      _undoTimer?.cancel();
      setState(() => _undoId = null);
      final index = widget.items.indexWhere((m) => m.id == id);
      if (!_paging && index >= 0 && !_zoomed && !_scrubbing) _goTo(index);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能撤销，请检查待删箱')));
      }
    } finally {
      _undoing = false;
    }
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    _decodeTimer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final hasItems = widget.items.isNotEmpty;
    final clampedIndex = hasItems
        ? _index.clamp(0, widget.items.length - 1)
        : 0;
    final currentItem = hasItems ? widget.items[clampedIndex] : null;
    final total = widget.total ?? widget.items.length;
    final positionText = '${clampedIndex + 1} / $total';
    final bg = ModalRoute.of(context) is PreviewRoute
        ? Colors.transparent
        : Colors.black;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _handleScroll,
            child: PageView.builder(
              controller: _pages,
              scrollDirection: Axis.horizontal,
              itemCount: widget.items.length,
              physics: (_zoomed || _scrubbing)
                  ? const NeverScrollableScrollPhysics()
                  : null,
              onPageChanged: (i) {
                // 越过中线只更新候选页，等滚动落稳再转交播放器和操作栏。
                _pendingIndex = i;
              },
              itemBuilder: (context, i) {
                final item = widget.items[i];
                final active = i == _index;
                final position = '${i + 1} / $total';
                if (item.isVideo) {
                  // 邻页采用与 VideoViewerPage 同构的轻量封面（零位移、零播放器实例）；
                  // 底部操作栏由外层 MediaPager 固定不动，只有中间内容在滑动。
                  return active
                      ? VideoViewerPage(
                          key: ValueKey('v-${item.id}'),
                          heroTag: '${widget.heroPrefix}-${item.id}',
                          item: item,
                          position: position,
                          readyToPlay: !_paging,
                          showBottomBar: false,
                          onChromeVisible: (v) {
                            if (mounted && _index == i && _chromeVisible != v) {
                              setState(() => _chromeVisible = v);
                            }
                          },
                          onHasTransport: (v) {
                            if (mounted &&
                                _index == i &&
                                _videoHasTransport != v) {
                              setState(() => _videoHasTransport = v);
                            }
                          },
                          onScrubbing: (v) {
                            if (mounted && _index == i && _scrubbing != v) {
                              setState(() => _scrubbing = v);
                            }
                          },
                          onScrubPreviewing: (v) {
                            if (mounted &&
                                _index == i &&
                                _scrubPreviewing != v) {
                              setState(() => _scrubPreviewing = v);
                            }
                          },
                          onBindPause: (fn) {
                            if (_index == i) _pauseActiveVideo = fn;
                          },
                        )
                      : VideoSlidePreview(
                          key: ValueKey('vs-${item.id}'),
                          item: item,
                          position: position,
                          showBottomBar: false,
                        );
                }
                return TickerMode(
                  key: ValueKey('p-${item.id}'),
                  enabled: active,
                  child: MediaViewerPage(
                    item: item,
                    paging: _paging,
                    position: position,
                    showBottomBar: false,
                    heroTag: active ? '${widget.heroPrefix}-${item.id}' : null,
                    onChromeVisible: (v) {
                      if (mounted && _index == i && _chromeVisible != v) {
                        setState(() => _chromeVisible = v);
                      }
                    },
                    onZoom: (v) {
                      if (mounted && _index == i && _zoomed != v) {
                        setState(() => _zoomed = v);
                      }
                    },
                  ),
                );
              },
            ),
          ),
          if (_undoId != null && _chromeVisible)
            Positioned(
              left: 0,
              right: 0,
              top: MediaQuery.paddingOf(context).top + 62,
              child: Center(
                child: Material(
                  color: const Color(0xee252528),
                  shape: const StadiumBorder(),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 18, right: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          '已移入待删箱',
                          style: TextStyle(color: Colors.white),
                        ),
                        TextButton(
                          onPressed: _paging ? null : _undo,
                          child: const Text('撤销'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // 固定不动的底部柔黑托底与操作胶囊：左右切换媒体时纹丝不动，仅中间内容滑动。
          // 渐变仅覆盖固定底栏自身高度，绝不蒙灰位于其上方的视频纯白播控条。
          if (currentItem != null) ...[
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Container(
                    height: safeBottom + 86,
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
              left: 0,
              right: 0,
              bottom: safeBottom + 14,
              child: IgnorePointer(
                ignoring: !_chromeVisible || _paging || _scrubbing,
                child: AnimatedOpacity(
                  opacity: _chromeVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!_videoHasTransport)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            positionText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontFeatures: AppText.tnum,
                            ),
                          ),
                        ),
                      AnimatedOpacity(
                        opacity: _scrubPreviewing ? 0.35 : 1,
                        duration: const Duration(milliseconds: 140),
                        child: PreviewActions(
                          item: currentItem,
                          onTrashChanged: _afterTrash,
                          trashBatch: _trashBatch,
                          trashSource:
                              widget.trashSource ??
                              switch (widget.heroPrefix) {
                                'album' => '相簿预览',
                                'similar' => '相似照片',
                                'review' => '高效整理',
                                _ => '足迹预览',
                              },
                          trashReason: widget.trashReasons?[currentItem.id],
                          beforeShare: () => _pauseActiveVideo?.call(),
                        ),
                      ),
                    ],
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

/// 打开查看器。任何列表里点图片都走这里，保证交互一致。
Future<void> openMediaViewer(
  BuildContext context,
  MediaItem item, {
  Object? heroTag,
  VoidCallback? onDelete,
  VoidCallback? onKeep,
}) async {
  await PreviewRoute.show(
    context,
    (_) => item.isVideo
        ? VideoViewerPage(
            item: item,
            heroTag: heroTag,
            onDelete: onDelete,
            onKeep: onKeep,
          )
        : MediaViewerPage(
            item: item,
            heroTag: heroTag,
            onDelete: onDelete,
            onKeep: onKeep,
          ),
  );
}
