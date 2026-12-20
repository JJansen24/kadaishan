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
  });

  final MediaItem item;
  final Object? heroTag;
  final VoidCallback? onDelete;
  final VoidCallback? onKeep;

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

  double _dragY = 0;

  @override
  void initState() {
    super.initState();
    _tc = TransformationController();
    _zoomCtrl =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          if (_zoomAnim != null) _tc.value = _zoomAnim!.value;
        });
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

    return MotionPhotoView(
      item: widget.item,
      fit: BoxFit.contain,
      child: image,
      builder: (photo, badge) => Scaffold(
        backgroundColor: Colors.black.withValues(alpha: 0.92 + 0.08 * progress),
        body: GestureDetector(
          onVerticalDragUpdate: (d) {
            if (_tc.value.getMaxScaleOnAxis() > 1.05) return; // 放大时让位给平移
            setState(() => _dragY += d.delta.dy);
          },
          onVerticalDragEnd: (_) {
            if (_dragY.abs() > 110) {
              Navigator.of(context).maybePop();
            } else {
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
                      onDoubleTapDown: _toggleZoom,
                      onDoubleTap: () {},
                      child: InteractiveViewer(
                        transformationController: _tc,
                        minScale: 1,
                        maxScale: 4,
                        child: photo,
                      ),
                    ),
                  ),
                ),
              ),
              // 顶部信息 + 关闭
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    8,
                    4 + MediaQuery.paddingOf(context).top,
                    8,
                    4,
                  ),
                  child: Row(
                    children: [
                      _CircleBtn(
                        icon: Icons.close_rounded,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 8),
                      badge,
                      const Spacer(),
                      if (widget.item.width > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${widget.item.width}×${widget.item.height}',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // 底部时间 + 快捷操作
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    22,
                    26,
                    22,
                    14 + MediaQuery.paddingOf(context).bottom,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.75),
                      ],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _dateLine(widget.item.createdAt),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _timeLine(widget.item.createdAt),
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white60,
                          letterSpacing: 0.6,
                        ),
                      ),
                      if (widget.onDelete != null || widget.onKeep != null) ...[
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            if (widget.onDelete != null)
                              Expanded(
                                child: _ActionBtn(
                                  icon: Icons.close_rounded,
                                  label: '待删',
                                  color: const Color(0xFFE8536A),
                                  onTap: () {
                                    Navigator.of(context).maybePop();
                                    widget.onDelete!();
                                  },
                                ),
                              ),
                            if (widget.onDelete != null &&
                                widget.onKeep != null)
                              const SizedBox(width: 12),
                            if (widget.onKeep != null)
                              Expanded(
                                child: _ActionBtn(
                                  icon: Icons.check_rounded,
                                  label: '保留',
                                  color: const Color(0xFF39CE8F),
                                  onTap: () {
                                    Navigator.of(context).maybePop();
                                    widget.onKeep!();
                                  },
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

  static String _dateLine(DateTime t) => '${t.year} 年 ${t.month} 月 ${t.day} 日';

  static String _timeLine(DateTime t) =>
      '${_weekdays[t.weekday - 1]} · ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _CircleBtn extends StatelessWidget {
  const _CircleBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.12),
        ),
        child: Icon(icon, size: 19, color: Colors.white),
      ),
    );
  }
}

class _ActionBtn extends StatelessWidget {
  const _ActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: color.withValues(alpha: 0.18),
          border: Border.all(color: color.withValues(alpha: 0.55), width: 1.2),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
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
  if (item.isVideo) {
    final action = await Navigator.of(context).push<VideoAction>(
      MaterialPageRoute(
        builder: (_) => VideoViewerPage(
          item: item,
          canDecide: onDelete != null && onKeep != null,
        ),
      ),
    );
    if (!context.mounted) return;
    if (action == VideoAction.mark) onDelete?.call();
    if (action == VideoAction.keep) onKeep?.call();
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
