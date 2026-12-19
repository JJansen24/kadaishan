import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 仅在足迹页使用。数据来源与精度见 README，GPS 不经过网络。
typedef GeoPoint = (double, double);

Future<List<String?>> lookupRegions(List<GeoPoint> points) async {
  if (points.isEmpty) return [];
  final json = await rootBundle.loadString('assets/regions.json');
  return compute(_lookup, (json, points));
}

List<String?> _lookup((String, List<GeoPoint>) request) {
  final raw = jsonDecode(request.$1) as Map<String, dynamic>;
  final regions = <String, List<List<int>>>{
    for (final entry in raw.entries)
      entry.key: [
        for (final ring in entry.value as List) List<int>.from(ring as List),
      ],
  };
  String? find(GeoPoint point) {
    final x = point.$2 * 10000, y = point.$1 * 10000;
    for (final region in regions.entries) {
      var inside = false;
      for (final r in region.value) {
        if (x < r[0] || y < r[1] || x > r[2] || y > r[3]) continue;
        // 奇偶规则同时处理岛屿与内环。前四项是包围盒。
        for (var i = 6; i < r.length; i += 2) {
          final y1 = r[i - 1], y2 = r[i + 1];
          if ((y1 > y) != (y2 > y) &&
              x < r[i - 2] + (r[i] - r[i - 2]) * (y - y1) / (y2 - y1)) {
            inside = !inside;
          }
        }
      }
      if (inside) return region.key;
    }
    return null;
  }

  final cache = <GeoPoint, String?>{};
  return [
    for (final point in request.$2) cache.putIfAbsent(point, () => find(point)),
  ];
}
