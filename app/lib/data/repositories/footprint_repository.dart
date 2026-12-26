import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/media_item.dart';
import '../services/region_lookup.dart';

/// 一个地理聚合点（城市/地区）
class FootprintRegion {
  FootprintRegion({
    required this.name,
    required this.items,
    required this.captions,
    this.coordinates = const {},
    required this.photos,
    required this.videos,
    required this.coverItems,
    required this.firstVisit,
    required this.lastVisit,
  });

  final String name;
  final List<MediaItem> items;
  final Map<String, String> captions;

  /// 每条回忆的原始拍摄 GPS 坐标 (WGS-84: lat, lng)，供足迹地图精准落点。
  final Map<String, GeoPoint> coordinates;
  final int photos;
  final int videos;
  final List<MediaItem> coverItems;
  final DateTime firstVisit;
  final DateTime lastVisit;

  int get total => photos + videos;
}

typedef _Row = Map<Object?, Object?>;
typedef _Place = ({String area, String caption});

class FootprintRepository {
  FootprintRepository({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('cn.fanpian/index');
  final MethodChannel _channel;
  int _generation = 0;
  int reused = 0, inspected = 0, unreadable = 0;
  void cancel() => _generation++;
  Future<void> clear() => _channel.invokeMethod('clear');

  /// 每次只接收仍有权限的项目。无 GPS 的命中项目不经平台通道返回。
  Future<List<FootprintRegion>> scan({
    void Function(List<FootprintRegion>)? onSnapshot,
  }) async {
    final run = ++_generation;
    reused = inspected = unreadable = 0;
    final watch = Stopwatch()..start();
    final buckets = <String, List<MediaItem>>{};
    final captions = <String, String>{};
    final coords = <String, GeoPoint>{};
    final changed = Stopwatch()..start();
    var lastCount = 0;
    void add(MediaItem item, String area, String caption, [GeoPoint? point]) {
      buckets.putIfAbsent(area, () => []).add(item);
      captions[item.id] = caption;
      if (point != null) coords[item.id] = point;
    }

    void publish() {
      if (onSnapshot == null ||
          lastCount == captions.length ||
          (lastCount > 0 && changed.elapsedMilliseconds < 1200)) {
        return;
      }
      onSnapshot(_regions(buckets, captions, coords));
      lastCount = captions.length;
      changed.reset();
    }

    String? cursor;
    while (run == _generation) {
      final page = await _channel.invokeMapMethod<String, Object?>('page', {
        'before': cursor,
      });
      if (run != _generation) return [];
      final next = page?['before'] as String?;
      if (next == null) break;
      if (cursor != null && int.parse(next) >= int.parse(cursor)) {
        throw StateError('媒体目录未能继续读取');
      }
      cursor = next;
      reused += page!['reused'] as int;
      final pending = <_Row>[];
      for (final row in (page['items'] as List).cast<_Row>()) {
        final area = row['area'] as String?;
        if (area != null) {
          final lat = (row['lat'] as num?)?.toDouble();
          final lng = (row['lng'] as num?)?.toDouble();
          final pt = (lat != null && lng != null && lat.isFinite && lng.isFinite)
              ? (lat, lng)
              : null;
          add(MediaItem.fromStore(row), area, row['caption'] as String, pt);
        } else {
          pending.add(row);
        }
      }
      publish();
      for (var i = 0; i < pending.length; i += 24) {
        if (run != _generation) return [];
        final batch = pending.skip(i).take(24).toList();
        final raw = await _channel.invokeMapMethod<String, List<Object?>>(
          'locations',
          {
            'ids': {
              for (final r in batch) r['id'] as String: r['video'] as bool,
            },
          },
        );
        if (run != _generation) return [];
        final points = <String, GeoPoint>{};
        for (final entry in raw!.entries) {
          if (entry.value.length != 2) continue;
          final lat = entry.value.first as double,
              lng = entry.value.last as double;
          if (lat.isFinite &&
              lng.isFinite &&
              lat.abs() <= 90 &&
              lng.abs() <= 180 &&
              (lat != 0 || lng != 0)) {
            points[entry.key] = (lat, lng);
          }
        }
        final names = await lookupPlaces(points.values.toList());
        if (run != _generation) return [];
        final records = <List<String>>[];
        final places = <String, _Place>{};
        var n = 0;
        for (final e in points.entries) {
          places[e.key] = _place(e.value, names[n++]);
        }
        for (final r in batch) {
          final id = r['id'] as String;
          // 文件打不开需下次重试，不能把授权错误写成“没有位置”。
          if (!raw.containsKey(id)) {
            unreadable++;
            continue;
          }
          final place = places[id];
          final pt = points[id];
          if (place != null) {
            add(MediaItem.fromStore(r), place.area, place.caption, pt);
          }
          records.add([
            id,
            r['version'] as String,
            place?.area ?? '',
            place?.caption ?? '',
            pt == null ? '' : pt.$1.toStringAsFixed(6),
            pt == null ? '' : pt.$2.toStringAsFixed(6),
          ]);
        }
        await _channel.invokeMethod<void>('save', {'rows': records});
        if (run != _generation) return [];
        inspected += batch.length;
        publish();
      }
    }
    if (kDebugMode) {
      debugPrint(
        'FanPian journey inspected=$inspected reused=$reused unreadable=$unreadable elapsedMs=${watch.elapsedMilliseconds}',
      );
    }
    return _regions(buckets, captions, coords);
  }

  _Place _place(GeoPoint point, ({String? area, String? city}) location) {
    final (lat, lng) = point;
    final area = location.area;
    final city =
        location.city ??
        (area == null || area == '台湾' ? _city(lat, lng) : null);
    final name =
        area ?? city ?? '${(lat * 2).round() / 2}°, ${(lng * 2).round() / 2}°';
    return (area: name, caption: city ?? area ?? '旅途');
  }

  @visibleForTesting
  Future<List<FootprintRegion>> group(
    List<({MediaItem item, double lat, double lng})> points,
  ) async {
    final names = await lookupPlaces([for (final e in points) (e.lat, e.lng)]);
    final buckets = <String, List<MediaItem>>{};
    final captions = <String, String>{};
    final coords = <String, GeoPoint>{};
    for (var i = 0; i < points.length; i++) {
      final e = points[i];
      final place = _place((e.lat, e.lng), names[i]);
      buckets.putIfAbsent(place.area, () => []).add(e.item);
      captions[e.item.id] = place.caption;
      coords[e.item.id] = (e.lat, e.lng);
    }
    return _regions(buckets, captions, coords);
  }

  List<FootprintRegion> _regions(
    Map<String, List<MediaItem>> buckets,
    Map<String, String> captions,
    Map<String, GeoPoint> coords,
  ) {
    final regions = <FootprintRegion>[];
    for (final bucket in buckets.entries) {
      final items = List<MediaItem>.of(bucket.value)
        ..sort((a, b) {
          final time = b.createdAt.compareTo(a.createdAt);
          return time == 0 ? a.id.compareTo(b.id) : time;
        });
      final first = items.first;
      final second =
          items
              .where((m) => captions[m.id] != captions[first.id])
              .firstOrNull ??
          items.where((m) => m.isVideo != first.isVideo).firstOrNull ??
          items.skip(1).firstOrNull;
      final videos = items.where((m) => m.isVideo).length;
      final regionCoords = <String, GeoPoint>{};
      for (final m in items) {
        final pt = coords[m.id];
        if (pt != null) regionCoords[m.id] = pt;
      }
      regions.add(
        FootprintRegion(
          name: bucket.key,
          items: items,
          captions: {for (final m in items) m.id: captions[m.id]!},
          coordinates: regionCoords,
          photos: items.length - videos,
          videos: videos,
          coverItems: [first, ?second],
          firstVisit: items.last.createdAt,
          lastVisit: first.createdAt,
        ),
      );
    }
    regions.sort((a, b) => b.lastVisit.compareTo(a.lastVisit));
    return regions;
  }

  /// 将单组经纬度解析为可读中文地名（完全离线，复用足迹地区与城市表）。
  static Future<String?> describeLocation(double lat, double lng) async {
    if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
      return null;
    }
    if (lat == 0 && lng == 0) return null;
    final place = (await lookupPlaces([(lat, lng)])).single;
    final area = place.area;
    final city =
        place.city ?? (area == null || area == '台湾' ? _city(lat, lng) : null);
    if (area != null && city != null && area != city) return '$area · $city';
    if (city != null) return city;
    if (area != null) return area;
    final ns = lat >= 0 ? 'N' : 'S';
    final ew = lng >= 0 ? 'E' : 'W';
    return '${lat.abs().toStringAsFixed(2)}°$ns, ${lng.abs().toStringAsFixed(2)}°$ew';
  }

  static const _fallbackCities = <String, (double, double, double)>{
    // name: (lat, lng, 半径度)
    '拉萨': (29.65, 91.12, .35),
    '乌鲁木齐': (43.82, 87.62, .4),
    '呼和浩特': (40.82, 111.66, .4),
    '南宁': (22.82, 108.37, .36),
    '苏州': (31.30, 120.59, .32),
    '天津': (39.12, 117.20, .38),
    '哈尔滨': (45.80, 126.53, .45),
    '长春': (43.88, 125.32, .35),
    '沈阳': (41.80, 123.43, .40),
    '大连': (38.92, 121.61, .35),
    '郑州': (34.75, 113.62, .35),
    '石家庄': (38.04, 114.51, .34),
    '太原': (37.87, 112.55, .34),
    '合肥': (31.82, 117.23, .34),
    '济南': (36.65, 117.00, .36),
    '福州': (26.08, 119.30, .38),
    '南昌': (28.68, 115.86, .36),
    '贵阳': (26.65, 106.63, .34),
    '兰州': (36.06, 103.83, .34),
    '银川': (38.49, 106.23, .32),
    '西宁': (36.62, 101.78, .32),
    '海口': (20.04, 110.32, .27),
    '台北': (25.04, 121.56, .23),
    '北京': (39.90, 116.40, 0.9),
    '上海': (31.23, 121.47, 0.7),
    '广州': (23.13, 113.26, 0.7),
    '深圳': (22.54, 114.06, 0.5),
    '杭州': (30.27, 120.15, 0.7),
    '成都': (30.57, 104.07, 0.8),
    '重庆': (29.56, 106.55, 1.0),
    '西安': (34.34, 108.94, 0.7),
    '南京': (32.06, 118.80, 0.6),
    '武汉': (30.59, 114.31, 0.7),
    '长沙': (28.23, 112.94, 0.6),
    '青岛': (36.07, 120.38, 0.6),
    '厦门': (24.48, 118.09, 0.4),
    '昆明': (25.04, 102.71, 0.7),
    '大理': (25.61, 100.27, 0.4),
    '丽江': (26.86, 100.23, 0.4),
    '桂林': (25.27, 110.29, 0.4),
    '三亚': (18.25, 109.51, 0.4),
    '清远': (23.68, 113.06, 0.4),
    '香港': (22.32, 114.17, 0.3),
    '澳门': (22.20, 113.54, 0.2),
    '东京': (35.68, 139.69, 0.6),
    '大阪': (34.69, 135.50, 0.5),
    '首尔': (37.57, 126.98, 0.5),
    '曼谷': (13.76, 100.50, 0.5),
    '新加坡': (1.35, 103.82, 0.3),
    '巴黎': (48.86, 2.35, 0.5),
    '伦敦': (51.51, -0.13, 0.6),
    '纽约': (40.71, -74.01, 0.6),
  };

  /// 供离线地图查询兜底城市坐标（如台北或境外城市）。
  static GeoPoint? fallbackCityPoint(String name) {
    final entry = _fallbackCities[name];
    return entry == null ? null : (entry.$1, entry.$2);
  }

  /// 未覆盖的区域保留原来的城市近似匹配。
  static String? _city(double lat, double lng) {
    String? best;
    var bestDist = double.infinity;
    for (final e in _fallbackCities.entries) {
      final (clat, clng, r) = e.value;
      final d = math.sqrt(math.pow(lat - clat, 2) + math.pow(lng - clng, 2));
      if (d < r && d < bestDist) {
        bestDist = d;
        best = e.key;
      }
    }
    return best;
  }
}
