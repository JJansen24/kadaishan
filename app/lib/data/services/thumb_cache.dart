import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/device_profile.dart';
import '../models/media_item.dart';

/// 缩略图内存缓存 —— 带 LRU 上限与「按尺寸分档」
///
/// 原版 App 被吐槽最多的就是"滑几分钟手机发烫"，
/// 根因是缩略图无限缓存 + 读原图。这里做四件事：
///   1. 只缓存缩略图字节，且限制总字节数（LRU 淘汰）
///   2. 按「尺寸档位」分别缓存，绝不让小图污染大图请求
///   3. 尺寸跟随真实显示尺寸 × 设备像素比，不再盲目降分辨率
///   4. 滑动窗口之外主动释放
///
/// ⚠️ 历史 bug：早期 key 只有 assetId，导致 180px 的小图被
/// 720px 的卡片请求命中，画面糊成一片。现在 key = id@size。
class ThumbCache {
  ThumbCache({this.maxBytes = 48 * 1024 * 1024});

  /// 缓存总预算（字节）。按字节而非条数，因为不同尺寸档位大小差异极大。
  final int maxBytes;

  final _map = <String, Uint8List>{};
  final _lru = <String>[];
  int _bytes = 0;

  int get size => _map.length;
  int get bytes => _bytes;

  static String keyOf(String id, int size) => '$id@$size';

  /// 取缓存。[size] 必须是请求尺寸；不做跨尺寸降级匹配，
  /// 因为糊图比空白更糟——空白至少会触发重新加载。
  Uint8List? get(String id, int size) {
    final k = keyOf(id, size);
    final v = _map[k];
    if (v != null) {
      _lru.remove(k);
      _lru.add(k);
    }
    return v;
  }

  /// 取「不小于 size 的任意一档」——用于先给个稍糊的占位再换高清，
  /// 避免白屏闪烁。找不到则返回 null。
  Uint8List? getAtLeast(String id, int size) {
    Uint8List? best;
    var bestSize = 1 << 30;
    for (final k in _map.keys) {
      if (!k.startsWith('$id@')) continue;
      final s = int.tryParse(k.substring(id.length + 1));
      if (s == null || s < size) continue;
      if (s < bestSize) {
        bestSize = s;
        best = _map[k];
      }
    }
    return best;
  }

  /// 取「不超过 size 的最大一档」——用于先糊后清，避免白屏
  Uint8List? getLargestBelow(String id, int size) {
    Uint8List? best;
    var bestSize = -1;
    for (final k in _map.keys) {
      if (!k.startsWith('$id@')) continue;
      final s = int.tryParse(k.substring(id.length + 1));
      if (s == null || s >= size) continue;
      if (s > bestSize) {
        bestSize = s;
        best = _map[k];
      }
    }
    return best;
  }

  void put(String id, int size, Uint8List bytes) {
    final k = keyOf(id, size);
    if (_map.containsKey(k)) {
      _bytes -= _map[k]!.length;
      _lru.remove(k);
    }
    _map[k] = bytes;
    _bytes += bytes.length;
    _lru.add(k);
    _evict();
  }

  void _evict() {
    while (_bytes > maxBytes && _lru.isNotEmpty) {
      final oldest = _lru.removeAt(0);
      final v = _map.remove(oldest);
      if (v != null) _bytes -= v.length;
    }
  }

  void clear() {
    _map.clear();
    _lru.clear();
    _bytes = 0;
  }

  /// 释放不在保留集合里的项（滑动窗口外）
  void retainOnly(Set<String> keep) {
    for (final k in _map.keys.toList()) {
      final at = k.lastIndexOf('@');
      final id = at < 0 ? k : k.substring(0, at);
      if (!keep.contains(id)) {
        _bytes -= _map[k]!.length;
        _map.remove(k);
        _lru.remove(k);
      }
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
    this.size = 720,
    ThumbCache? cache,
  }) : cache = cache ?? ThumbCache();

  final int ahead;
  final int behind;
  final ThumbCache cache;
  final int size;

  int _generation = 0;

  /// 为当前游标预取窗口内的缩略图
  ///
  /// [queue] 当前队列，[cursor] 当前位置。
  /// [size] 与前台卡片一致的请求尺寸，保证命中同一档缓存。
  Future<void> warmAround(List<MediaItem> queue, int cursor, {int? size}) async {
    if (queue.isEmpty) return;
    final gen = ++_generation;
    final sz = size ?? this.size;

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
      await _ensure(queue[idx], sz);
    }
  }

  Future<void> _ensure(MediaItem item, int size) async {
    if (cache.get(item.id, size) != null) return;
    try {
      final bytes = await item.asset.thumbnailDataWithSize(
        ThumbnailSize.square(size),
        quality: 85,
      );
      if (bytes != null) cache.put(item.id, size, bytes);
    } catch (_) {
      // 单张失败忽略
    }
  }

  void dispose() => cache.clear();
}

/// 全局缓存实例
///
/// 预算按字节：48MB 大约能装 20 张 720 缩略图或 60 张 320 小图，
/// 低端机内存紧张时压到 28MB。
final thumbCache = ThumbCache(
  maxBytes: DeviceProfile.lowEnd ? 28 * 1024 * 1024 : 48 * 1024 * 1024,
);

/// 让 MediaThumb 能复用缓存
class CachedThumbLoader {
  static Future<Uint8List?> load(MediaItem item, int size) async {
    final cached = thumbCache.get(item.id, size);
    if (cached != null) return cached;
    try {
      final bytes = await item.asset.thumbnailDataWithSize(
        ThumbnailSize.square(size),
        quality: 85,
      );
      if (bytes != null) thumbCache.put(item.id, size, bytes);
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
