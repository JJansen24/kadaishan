import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/models/media_item.dart';
import '../data/services/thumb_cache.dart';

/// 媒体缩略图 —— 全 App 唯一读图入口
///
/// 性能约束（来自技术方案）：
/// - 只读系统缩略图，绝不读原图
/// - 走全局 LRU 缓存，避免重复解码
/// - 用 Image.memory + gaplessPlayback，避免重建时闪烁
class MediaThumb extends StatefulWidget {
  const MediaThumb({
    super.key,
    required this.item,
    this.thumbSize = 720,
    this.fit = BoxFit.cover,
    this.showVideoBadge = true,
  });

  final MediaItem item;
  final int thumbSize;
  final BoxFit fit;
  final bool showVideoBadge;

  @override
  State<MediaThumb> createState() => _MediaThumbState();
}

class _MediaThumbState extends State<MediaThumb> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MediaThumb old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id) {
      _bytes = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    // 先看缓存，命中即同步渲染，无闪烁
    final cached = thumbCache.get(widget.item.id);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _loading = false;
        });
      }
      return;
    }

    final data = await CachedThumbLoader.load(widget.item, widget.thumbSize);
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Stack(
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
    }
    return _placeholder(context);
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
