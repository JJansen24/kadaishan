import 'dart:async';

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
///   4. 内存压力下主动释放
///
/// ⚠️ 历史 bug：早期 key 只有 assetId，导致 180px 的小图被
/// 720px 的卡片请求命中，画面糊成一片。现在 key = id@size。
class ThumbCache {
  ThumbCache({this.maxBytes = 48 * 1024 * 1024, this.loader = _thumbnail});
  final Future<Uint8List?> Function(MediaItem, int) loader;

  static Future<Uint8List?> _thumbnail(MediaItem item, int size) =>
      item.asset.thumbnailDataWithSize(ThumbnailSize.square(size), quality: 85);

  /// 缓存总预算（字节）。按字节而非条数，因为不同尺寸档位大小差异极大。
  final int maxBytes;

  final _map = <String, Uint8List>{};
  final _sizes = <String, Set<int>>{};
  final _pending =
      <
        String,
        ({Future<Uint8List?> result, List<bool Function()> consumers})
      >{};
  final _waiters = <({Completer<void> ready, int Function()? priority})>[];
  void _releaseSlot() {
    if (_waiters.isEmpty) {
      _active--;
      return;
    }
    // 滚动会改变优先级，等空出解码槽位时再选择；同优先级仍按入队顺序。
    var best = 0;
    var score = _waiters.first.priority?.call() ?? 0;
    for (var i = 1; i < _waiters.length; i++) {
      final current = _waiters[i].priority?.call() ?? 0;
      if (current > score) {
        best = i;
        score = current;
      }
    }
    _waiters.removeAt(best).ready.complete();
  }

  int _active = 0;
  int _epoch = 0;
  int _bytes = 0;

  int get size => _map.length;
  int get bytes => _bytes;

  static String keyOf(String id, int size) => '$id@$size';

  /// 取缓存。[size] 必须是请求尺寸；不做跨尺寸降级匹配，
  /// 因为糊图比空白更糟——空白至少会触发重新加载。
  Uint8List? get(String id, int size) {
    final k = keyOf(id, size);
    final v = _map.remove(k);
    if (v != null) _map[k] = v;
    return v;
  }

  Uint8List? _closest(String id, int size, {required bool larger}) {
    final sizes = _sizes[id];
    if (sizes == null) return null;
    int? best;
    for (final s in sizes) {
      if (larger
          ? s >= size && (best == null || s < best)
          : s < size && (best == null || s > best)) {
        best = s;
      }
    }
    return best == null ? null : get(id, best);
  }

  Uint8List? getAtLeast(String id, int size) =>
      _closest(id, size, larger: true);
  Uint8List? getLargestBelow(String id, int size) =>
      _closest(id, size, larger: false);

  void put(String id, int size, Uint8List bytes) {
    final key = keyOf(id, size);
    _bytes -= _map.remove(key)?.length ?? 0;
    _map[key] = bytes;
    _sizes.putIfAbsent(id, () => <int>{}).add(size);
    _bytes += bytes.length;
    while (_bytes > maxBytes && _map.isNotEmpty) {
      final oldest = _map.keys.first;
      final at = oldest.lastIndexOf('@');
      final owner = oldest.substring(0, at);
      _bytes -= _map.remove(oldest)!.length;
      final sizes = _sizes[owner]!..remove(int.parse(oldest.substring(at + 1)));
      if (sizes.isEmpty) _sizes.remove(owner);
    }
  }

  void clear() {
    _epoch++;
    _map.clear();
    _pending.clear();
    _sizes.clear();
    _bytes = 0;
  }

  /// 前台与预取共用一个请求，同一档在途只读一次。
  Future<Uint8List?> load(
    MediaItem item,
    int size, {
    bool Function()? needed,
    int Function()? priority,
  }) {
    final cached = getAtLeast(item.id, size);
    if (cached != null) return Future.value(cached);
    final key = keyOf(item.id, size);
    final consumer = needed ?? () => true;
    final existing = _pending[key];
    if (existing != null) {
      existing.consumers.add(consumer);
      return existing.result;
    }
    final consumers = [consumer];
    final epoch = _epoch;
    final result = Future.microtask(
      () => _fetch(item, size, key, epoch, consumers, priority),
    );
    _pending[key] = (result: result, consumers: consumers);
    return result;
  }

  Future<Uint8List?> _fetch(
    MediaItem item,
    int size,
    String key,
    int epoch,
    List<bool Function()> consumers,
    int Function()? priority,
  ) async {
    if (_active >= DeviceProfile.thumbConcurrency) {
      final ready = Completer<void>();
      _waiters.add((ready: ready, priority: priority));
      await ready.future;
    } else {
      _active++;
    }
    try {
      // 多个卡片和网格可能同时等待同一张图。仅在全部离屏时跳过原生解码。
      if (_epoch != epoch || !consumers.any((needed) => needed())) return null;
      final bytes = await loader(item, size);
      if (bytes != null && epoch == _epoch) put(item.id, size, bytes);
      return bytes;
    } catch (_) {
      return null;
    } finally {
      if (epoch == _epoch) _pending.remove(key);
      _releaseSlot();
    }
  }
}

/// 顺序预取当前和后续几张，窗口外由全局 LRU 按字节淘汰。
class ThumbPreloader {
  ThumbPreloader({this.ahead = 3, this.size = 720, ThumbCache? cache})
    : cache = cache ?? thumbCache;

  final int ahead;

  final ThumbCache cache;
  final int size;

  int _generation = 0;

  /// 为当前游标预取窗口内的缩略图
  ///
  /// [queue] 当前队列，[cursor] 当前位置。
  /// [size] 与前台卡片一致的请求尺寸，保证命中同一档缓存。
  Future<void> warmAround(
    List<MediaItem> queue,
    int cursor, {
    int? size,
  }) async {
    if (queue.isEmpty) return;
    final gen = ++_generation;
    final sz = size ?? this.size;

    for (var i = cursor; i <= cursor + ahead && i < queue.length; i++) {
      if (gen != _generation) return;
      await cache.load(queue[i], sz, needed: () => gen == _generation);
    }
  }

  void dispose() => _generation++;
}

/// 全局缓存实例
///
/// 预算按字节：48MB 大约能装 20 张 720 缩略图或 60 张 320 小图，
/// 低端机内存紧张时压到 28MB。
final thumbCache = ThumbCache(
  maxBytes: DeviceProfile.lowEnd ? 28 * 1024 * 1024 : 48 * 1024 * 1024,
);

/// 分页加载器 —— 供列表/网格复用
class PagedMediaLoader {
  PagedMediaLoader({required this.path, this.pageSize = 60});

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
