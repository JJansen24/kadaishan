import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import '../../../data/models/media_item.dart';

/// 只保存排版坐标。翻页时接着两列的底部排，不重算之前的照片。
class AlbumLayout {
  static const gap = 9.0;
  final _geometry = <SliverGridGeometry>[];
  final _ends = <double>[];
  final _bottom = [0.0, 0.0];
  double _width = 0;
  double _top = 0, _height = 0;
  bool _forward = true;

  void reset() {
    _geometry.clear();
    _ends.clear();
    _bottom[0] = _bottom[1] = 0;
  }

  void update(List<MediaItem> items, double width) {
    if (_width != width || items.length < _geometry.length) {
      reset();
      _width = width;
    }
    final column = (width - gap) / 2;
    for (var i = _geometry.length; i < items.length; i++) {
      final asset = items[i].asset;
      final w = asset.orientatedWidth, h = asset.orientatedHeight;
      final ratio = w > 0 && h > 0 ? (w / h).clamp(.54, 2.1) : 1.0;
      final side = _bottom[0] <= _bottom[1] ? 0 : 1;
      final tile = SliverGridGeometry(
        scrollOffset: _bottom[side],
        crossAxisOffset: side * (column + gap),
        mainAxisExtent: column / ratio,
        crossAxisExtent: column,
      );
      _geometry.add(tile);
      _bottom[side] = tile.trailingScrollOffset + gap;
      _ends.add(math.max(_bottom[0], _bottom[1]) - gap);
    }
  }

  /// 连续翻页或跳过待删项时，即使对应格子尚未构建也能定位。
  double? revealOffset(int index, double top, double height) {
    if (index < 0 || index >= _geometry.length || height <= 0) return null;
    final tile = _geometry[index];
    final center = tile.scrollOffset + tile.mainAxisExtent / 2;
    if (center >= top && center < top + height) return null;
    if (tile.mainAxisExtent >= height) return center - height / 2;
    return center < top
        ? tile.scrollOffset
        : tile.trailingScrollOffset - height;
  }

  void viewport(double offset, double height) {
    if (_top != offset) _forward = offset > _top;
    _top = offset;
    _height = height;
  }

  /// 可见项优先。沿滑动方向的下一屏先于另一侧进入解码队列。
  int priority(int index) {
    if (index >= _geometry.length) return -1;
    final tile = _geometry[index];
    if (tile.trailingScrollOffset < _top) return _forward ? -1 : 1;
    if (tile.scrollOffset >= _top + _height) return _forward ? 1 : -1;
    return 3;
  }
}

class _GridGeometry extends SliverGridLayout {
  const _GridGeometry(this._geometry, this._ends);
  final List<SliverGridGeometry> _geometry;
  final List<double> _ends;

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) => _geometry[index];

  @override
  double computeMaxScrollOffset(int childCount) =>
      childCount == 0 ? 0 : _ends[childCount - 1];

  // 起点和累计最大终点均单调，快速滚动时二分定位，不逐个构建中间的图片。
  int _firstAfter(double offset, {required bool end}) {
    var lo = 0, hi = _geometry.length;
    while (lo < hi) {
      final mid = (lo + hi) >>> 1;
      final value = end ? _ends[mid] : _geometry[mid].scrollOffset;
      if (value <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) =>
      math.min(_geometry.length - 1, _firstAfter(scrollOffset, end: true));

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) =>
      math.max(0, _firstAfter(scrollOffset, end: false) - 1);
}

class AlbumGridDelegate extends SliverGridDelegate {
  AlbumGridDelegate(this.layout, this.items);
  final AlbumLayout layout;
  final List<MediaItem> items;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    layout.update(items, constraints.crossAxisExtent);
    layout.viewport(constraints.scrollOffset, constraints.remainingPaintExtent);
    return _GridGeometry(layout._geometry, layout._ends);
  }

  @override
  bool shouldRelayout(AlbumGridDelegate oldDelegate) => true;
}
