import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';

/// 缩略图内存缓存 —— 带 LRU 上限
///
/// 原版 App 被吐槽最多的就是"滑几分钟手机发烫"，
/// 根因是缩略图无限缓存 + 读原图。这里做三件事：
///   1. 只缓存解码后的字节，且限制总条数（LRU 淘汰）
///   2. 只请求屏幕所需尺寸（不读原图）
///   3. 滑动窗口之外主动释放
class ThumbCache {
  ThumbCache({this.maxEntries = 60, this.thumbSize = 720});

  final int maxEntries;
  final int thumbSize;

  final _map = <String, Uint8List>{};
  final _lru = <String>[];

  int get size => _map.length;

  Uint8List? get(String id) {
    final v = _map[id];
    if (v != null) {
      // 命中，刷新 LRU
      _lru.remove(id);
      _lru.add(id);
    }
    return v;
  }

  void put(String id, Uint8List bytes) {
    if (_map.containsKey(id)) {
      _lru.remove(id);
    }
    _map[id] = bytes;
    _lru.add(id);
    while (_map.length > maxEntries) {
      final oldest = _lru.removeAt(0);
      _map.remove(oldest);
    }
  }

  void clear() {
    _map.clear();
    _lru.clear();
  }

  /// 释放不在保留集合里的项（滑动窗口外）
  void retainOnly(Set<String> keep) {
    final drop = _map.keys.where((id) => !keep.contains(id)).toList();
    for (final id in drop) {
      _map.remove(id);
      _lru.remove(id);
    }
  }
}

/// 预加载器 —— 只预取当前卡 ±N 张
///
/// 技术方案要求"预加载窗口 ±3 张，超出即释放"。
class ThumbPreloader {
  ThumbPreloader({
    this.ahead = 3,
    this.behind = 1,
    ThumbCache? cache,
  }) : cache = cache ?? ThumbCache();

  final int ahead;
  final int behind;
  final ThumbCache cache;

  int _generation = 0;

  /// 为当前游标预取窗口内的缩略图
  ///
  /// [queue] 当前队列，[cursor] 当前位置。
  Future<void> warmAround(List<MediaItem> queue, int cursor) async {
    if (queue.isEmpty) return;
    final gen = ++_generation;

    final start = (cursor - behind).clamp(0, queue.length - 1);
    final end = (cursor + ahead).clamp(0, queue.length - 1);

    // 先释放窗口外的
    final keep = <String>{
      for (var i = start; i <= end; i++) queue[i].id,
    };
    cache.retainOnly(keep);

    // 再按优先级预取：当前 > 后一张 > 更远
    for (var offset = 0; offset <= ahead + behind; offset++) {
      if (gen != _generation) return; // 用户已滑走，放弃这批
      final idx = cursor + offset;
      if (idx < start || idx > end) continue;
      if (idx >= queue.length) continue;
      await _ensure(queue[idx]);
    }
  }

  Future<void> _ensure(MediaItem item) async {
    if (cache.get(item.id) != null) return;
    try {
      final bytes = await item.asset.thumbnailDataWithSize(
        ThumbnailSize.square(cache.thumbSize),
        quality: 80,
      );
      if (bytes != null) cache.put(item.id, bytes);
    } catch (_) {
      // 单张失败忽略
    }
  }

  void dispose() => cache.clear();
}

/// 全局缓存实例（整理页共用）
final thumbCache = ThumbCache(maxEntries: 80, thumbSize: 1080);

/// 让 MediaThumb 能复用缓存
class CachedThumbLoader {
  static Future<Uint8List?> load(MediaItem item, int size) async {
    final cached = thumbCache.get(item.id);
    if (cached != null) return cached;
    try {
      final bytes = await item.asset.thumbnailDataWithSize(
        ThumbnailSize.square(size),
        quality: 80,
      );
      if (bytes != null) thumbCache.put(item.id, bytes);
      return bytes;
    } catch (_) {
      return null;
    }
  }
}

/// 分页加载器 —— 供列表/网格复用
class PagedMediaLoader {
  PagedMediaLoader({
    required this.path,
    this.pageSize = 60,
  });

  final AssetPathEntity path;
  final int pageSize;

  final List<MediaItem> _items = [];
  bool _hasMore = true;
  bool _loading = false;
  int _page = 0;

  List<MediaItem> get items => List.unmodifiable(_items);
  bool get hasMore => _hasMore;
  bool get loading => _loading;

  Future<void> loadNext() async {
    if (_loading || !_hasMore) return;
    _loading = true;
    try {
      final batch = await path.getAssetListPaged(page: _page, size: pageSize);
      if (batch.isEmpty) {
        _hasMore = false;
      } else {
        _items.addAll(batch.map(MediaItem.fromAsset));
        _page++;
        if (batch.length < pageSize) _hasMore = false;
      }
    } finally {
      _loading = false;
    }
  }
}
