import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef GeoPoint = (double, double);
typedef _Edge = ({String name, int x1, int y1, int x2, int y2});
typedef _Bands = Map<int, List<_Edge>>;

// 经纬度存为万分之一度。每 0.1 度纬度只检查可能相交的边。
const _step = 1000;
Future<_Bands>? _prepared;

Future<_Bands> _prepare() async {
  final json = await rootBundle.loadString('assets/regions.json');
  return compute(_buildBands, json);
}

_Bands _buildBands(String json) {
  final raw = jsonDecode(json) as Map<String, dynamic>;
  final bands = <int, List<_Edge>>{};
  for (final region in raw.entries) {
    for (final ring in region.value as List) {
      final r = List<int>.from(ring as List);
      for (var i = 6; i < r.length; i += 2) {
        final y1 = r[i - 1], y2 = r[i + 1];
        if (y1 == y2) continue;
        final edge = (name: region.key, x1: r[i - 2], y1: y1, x2: r[i], y2: y2);
        final first = (y1 < y2 ? y1 : y2) ~/ _step;
        final last = (y1 < y2 ? y2 : y1) ~/ _step;
        for (var band = first; band <= last; band++) {
          (bands[band] ??= []).add(edge);
        }
      }
    }
  }
  return bands;
}

/// 首次使用在后台解析一次，后续批次复用边索引，不缓存个人坐标。
Future<List<String?>> lookupRegions(List<GeoPoint> points) async {
  if (points.isEmpty) return [];
  final bands = await (_prepared ??= _prepare());
  String? find(GeoPoint point) {
    final x = point.$2 * 10000, y = point.$1 * 10000;
    final edges = bands[y ~/ _step];
    if (edges == null) return null;
    final inside = <String>{};
    for (final e in edges) {
      if ((e.y1 > y) != (e.y2 > y) &&
          x < e.x1 + (e.x2 - e.x1) * (y - e.y1) / (e.y2 - e.y1)) {
        if (!inside.remove(e.name)) inside.add(e.name);
      }
    }
    return inside.firstOrNull;
  }

  final cache = <GeoPoint, String?>{};
  return [for (final p in points) cache.putIfAbsent(p, () => find(p))];
}
