import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/models/media_item.dart';
import '../data/services/thumb_cache.dart';

/// 媒体缩略图 —— 全 App 唯一读图入口
///
/// 清晰度原则：请求尺寸 = 实际显示尺寸 × 设备像素比，
/// 不再因为「低端机」而降低分辨率。性能由缓存与并发控制承担。
///
/// 加载顺序（先糊后清）：
///   1. 缓存里有没有≤目标尺寸的任意一档 → 立即显示，避免白屏
///   2. 后台按目标尺寸请求 → 拿到后替换（gaplessPlayback 不闪）
///   3. 只有目标尺寸确实更大时才做第 2 步
class MediaThumb extends StatefulWidget {
  const MediaThumb({
    super.key,
    required this.item,
    required this.size,
    this.fit = BoxFit.cover,
    this.showVideoBadge = true,
    this.heroTag,
  });

  final MediaItem item;

  /// 请求的缩略图物理像素边长。用 DeviceProfile.px(layoutSize) 计算。
  final int size;

  final BoxFit fit;
  final bool showVideoBadge;

  /// 传入后自动包一层 Hero，供点击放大时做共享元素转场
  final Object? heroTag;

  @override
  State<MediaThumb> createState() => _MediaThumbState();
}

class _MediaThumbState extends State<MediaThumb> {
  Uint8List? _bytes;
  bool _loading = true;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MediaThumb old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id || old.size != widget.size) {
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final reqId = ++_requestId;

    // 1. 精确命中，直接同步渲染
    final exact = thumbCache.get(widget.item.id, widget.size);
    if (exact != null) {
      if (mounted) {
        setState(() {
          _bytes = exact;
          _loading = false;
        });
      }
      return;
    }

    // 2. 有更大的一档也能先用（不会糊，顶多浪费点内存）
    final bigger = thumbCache.getAtLeast(widget.item.id, widget.size);
    if (bigger != null) {
      if (mounted) {
        setState(() {
          _bytes = bigger;
          _loading = false;
        });
      }
      return;
    }

    // 3. 有更小的一档 → 先顶上，同时继续请求目标尺寸
    final smaller = thumbCache.getLargestBelow(widget.item.id, widget.size);
    if (smaller != null && mounted) {
      setState(() {
        _bytes = smaller;
        _loading = false;
      });
    }

    final data = await CachedThumbLoader.load(widget.item, widget.size);
    if (!mounted || reqId != _requestId) return;
    if (data != null) {
      setState(() {
        _bytes = data;
        _loading = false;
      });
    } else if (_bytes == null) {
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (_bytes != null) {
      child = Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(
            _bytes!,
            fit: widget.fit,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          ),
          if (widget.showVideoBadge && widget.item.isVideo) _videoBadge(),
        ],
      );
    } else {
      child = _placeholder(context);
    }

    if (widget.heroTag != null) {
      child = Hero(tag: widget.heroTag!, child: child);
    }
    return child;
  }

  Widget _videoBadge() {
    final secs = (widget.item.durationMs / 1000).round();
    final label = secs >= 60
        ? '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}'
        : '0:${secs.toString().padLeft(2, '0')}';
    return Positioned(
      right: 8,
      bottom: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.play_arrow_rounded, size: 12, color: Colors.white),
            const SizedBox(width: 2),
            Text(
              label,
              style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.4, -1),
          end: Alignment(0.3, 1),
          colors: [Color(0xFFE8E4DA), Color(0xFFD7D2C6)],
        ),
      ),
      child: _loading
          ? const SizedBox.shrink()
          : Icon(
              Icons.image_not_supported_outlined,
              size: 28,
              color: Colors.black.withValues(alpha: 0.18),
            ),
    );
  }
}

/// 图片查看器的共享工具 —— 计算查看原图/大图的合适尺寸
class MediaViewSize {
  MediaViewSize._();

  /// 全屏查看时请求的尺寸：屏幕短边 × dpr，封顶 2048。
  /// 再大对肉眼没意义，只会吃内存。
  static int fullscreen(BuildContext context) {
    final media = MediaQuery.of(context);
    final shortSide = math.min(media.size.width, media.size.height);
    final px = (shortSide * media.devicePixelRatio).round();
    return px.clamp(720, 2048);
  }
}
