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
          final pt =
              (lat != null && lng != null && lat.isFinite && lng.isFinite)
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
        final points = <String, GeoPoint>{};
        final needExif = <String, bool>{};
        for (final r in batch) {
          final id = r['id'] as String;
          final lat = (r['lat'] as num?)?.toDouble();
          final lng = (r['lng'] as num?)?.toDouble();
          if (lat != null &&
              lng != null &&
              lat.isFinite &&
              lng.isFinite &&
              lat.abs() <= 90 &&
              lng.abs() <= 180 &&
              (lat != 0 || lng != 0)) {
            // 缓存版本升级时已存有坐标，直接复算新地名，免去重读原图 EXIF。
            points[id] = (lat, lng);
          } else {
            needExif[id] = r['video'] as bool;
          }
        }
        final Map<String, List<Object?>> raw = needExif.isEmpty
            ? const {}
            : (await _channel.invokeMapMethod<String, List<Object?>>(
                    'locations',
                    {'ids': needExif},
                  ) ??
                  const {});
        if (run != _generation) return [];
        for (final entry in raw.entries) {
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
          if (needExif.containsKey(id) && !raw.containsKey(id)) {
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
        (area == '台湾'
            ? _nearestTaiwanCity(lat, lng)
            : (area == null ? _nearestFallbackCity(lat, lng) : null));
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

  /// 仅按真实拍摄点筛选，不拿城市中心或地图偏移后的坐标估算距离。
  FootprintRegion? nearby(
    List<FootprintRegion> regions,
    GeoPoint origin,
    String excludeId,
  ) {
    const rad = math.pi / 180;
    final items = <MediaItem>[];
    final captions = <String, String>{};
    final coords = <String, GeoPoint>{};
    final limit = math.pow(math.sin(500 / (2 * 6371000)), 2);
    final cos = math.cos(origin.$1 * rad);
    for (final region in regions) {
      for (final item in region.items) {
        if (item.id == excludeId) continue;
        final point = region.coordinates[item.id];
        if (point == null || (point.$1 - origin.$1).abs() > .005) continue;
        final y = math.sin((point.$1 - origin.$1) * rad / 2);
        final x = math.sin((point.$2 - origin.$2) * rad / 2);
        if (y * y + cos * math.cos(point.$1 * rad) * x * x <= limit) {
          items.add(item);
          captions[item.id] = region.captions[item.id] ?? region.name;
          coords[item.id] = point;
        }
      }
    }
    if (items.isEmpty) return null;
    return _regions({'附近 500 米': items}, captions, coords).single;
  }

  /// 将单组经纬度解析为可读中文地名（完全离线，复用足迹地区与最近城市表）。
  static Future<String?> describeLocation(double lat, double lng) async {
    if (!lat.isFinite || !lng.isFinite || lat.abs() > 90 || lng.abs() > 180) {
      return null;
    }
    if (lat == 0 && lng == 0) return null;
    final place = (await lookupPlaces([(lat, lng)])).single;
    final area = place.area;
    final city =
        place.city ??
        (area == '台湾'
            ? _nearestTaiwanCity(lat, lng)
            : (area == null ? _nearestFallbackCity(lat, lng) : null));
    if (area != null && city != null && area != city) return '$area · $city';
    if (city != null) return city;
    if (area != null) return area;
    final ns = lat >= 0 ? 'N' : 'S';
    final ew = lng >= 0 ? 'E' : 'W';
    return '${lat.abs().toStringAsFixed(2)}°$ns, ${lng.abs().toStringAsFixed(2)}°$ew';
  }

  /// 台湾地区主要县市坐标（供台湾省内精准匹配城市与地图落点）。
  static const _taiwanCities = <String, GeoPoint>{
    '台北': (25.033, 121.565),
    '新北': (25.012, 121.465),
    '基隆': (25.128, 121.742),
    '桃园': (24.993, 121.301),
    '新竹': (24.804, 120.968),
    '苗栗': (24.560, 120.821),
    '台中': (24.148, 120.674),
    '彰化': (24.052, 120.516),
    '南投': (23.916, 120.687),
    '云林': (23.709, 120.431),
    '嘉义': (23.480, 120.449),
    '台南': (22.999, 120.227),
    '高雄': (22.627, 120.301),
    '屏东': (22.676, 120.493),
    '宜兰': (24.757, 121.753),
    '花莲': (23.987, 121.601),
    '台东': (22.758, 121.144),
    '澎湖': (23.571, 119.579),
    '金门': (24.449, 118.377),
    '马祖': (26.150, 119.951),
  };

  /// 海外及周边主要旅行城市坐标（与国内 454 城多边形互补，彻底减少原始经纬度露出）。
  static const _fallbackCities = <String, GeoPoint>{
    // 中国境内/港澳台常用地标兜底坐标（兼供地图查询）
    '拉萨': (29.65, 91.12),
    '乌鲁木齐': (43.82, 87.62),
    '呼和浩特': (40.82, 111.66),
    '南宁': (22.82, 108.37),
    '苏州': (31.30, 120.59),
    '天津': (39.12, 117.20),
    '哈尔滨': (45.80, 126.53),
    '长春': (43.88, 125.32),
    '沈阳': (41.80, 123.43),
    '大连': (38.92, 121.61),
    '郑州': (34.75, 113.62),
    '石家庄': (38.04, 114.51),
    '太原': (37.87, 112.55),
    '合肥': (31.82, 117.23),
    '济南': (36.65, 117.00),
    '福州': (26.08, 119.30),
    '泉州': (24.87, 118.68),
    '南昌': (28.68, 115.86),
    '贵阳': (26.65, 106.63),
    '兰州': (36.06, 103.83),
    '银川': (38.49, 106.23),
    '西宁': (36.62, 101.78),
    '海口': (20.04, 110.32),
    '北京': (39.90, 116.40),
    '上海': (31.23, 121.47),
    '广州': (23.13, 113.26),
    '深圳': (22.54, 114.06),
    '惠州': (23.11, 114.42),
    '珠海': (22.27, 113.58),
    '杭州': (30.27, 120.15),
    '成都': (30.57, 104.07),
    '重庆': (29.56, 106.55),
    '西安': (34.34, 108.94),
    '南京': (32.06, 118.80),
    '武汉': (30.59, 114.31),
    '长沙': (28.23, 112.94),
    '青岛': (36.07, 120.38),
    '厦门': (24.48, 118.09),
    '昆明': (25.04, 102.71),
    '大理': (25.61, 100.27),
    '丽江': (26.86, 100.23),
    '桂林': (25.27, 110.29),
    '三亚': (18.25, 109.51),
    '清远': (23.68, 113.06),
    '香港': (22.32, 114.17),
    '澳门': (22.20, 113.54),
    // 东亚
    '东京': (35.68, 139.69),
    '横滨': (35.44, 139.64),
    '大阪': (34.69, 135.50),
    '京都': (35.01, 135.77),
    '神户': (34.69, 135.20),
    '奈良': (34.69, 135.80),
    '名古屋': (35.18, 136.91),
    '福冈': (33.59, 130.40),
    '长崎': (32.75, 129.88),
    '熊本': (32.80, 130.71),
    '鹿儿岛': (31.60, 130.56),
    '冲绳': (26.21, 127.68),
    '广岛': (34.39, 132.46),
    '仙台': (38.27, 140.87),
    '札幌': (43.06, 141.35),
    '函馆': (41.77, 140.73),
    '首尔': (37.57, 126.98),
    '仁川': (37.46, 126.71),
    '釜山': (35.18, 129.08),
    '大邱': (35.87, 128.60),
    '济州岛': (33.50, 126.53),
    '平壤': (39.04, 125.76),
    '乌兰巴托': (47.92, 106.92),
    // 东南亚
    '曼谷': (13.76, 100.50),
    '清迈': (18.79, 98.98),
    '清莱': (19.91, 99.83),
    '普吉岛': (7.88, 98.39),
    '甲米': (8.09, 98.91),
    '苏梅岛': (9.51, 100.01),
    '芭堤雅': (12.93, 100.88),
    '华欣': (12.57, 99.96),
    '新加坡': (1.35, 103.82),
    '吉隆坡': (3.14, 101.69),
    '槟城': (5.41, 100.33),
    '兰卡威': (6.35, 99.80),
    '马六甲': (2.19, 102.25),
    '新山': (1.49, 103.74),
    '亚庇': (5.98, 116.07),
    '仙本那': (4.48, 118.61),
    '古晋': (1.55, 110.35),
    '雅加达': (-6.21, 106.85),
    '巴厘岛': (-8.65, 115.22),
    '泗水': (-7.25, 112.75),
    '日惹': (-7.80, 110.37),
    '河内': (21.03, 105.85),
    '胡志明市': (10.82, 106.63),
    '岘港': (16.05, 108.20),
    '芽庄': (12.24, 109.20),
    '富国岛': (10.29, 103.98),
    '马尼拉': (14.60, 120.98),
    '宿务': (10.32, 123.89),
    '长滩岛': (11.97, 121.92),
    '金边': (11.56, 104.92),
    '暹粒': (13.36, 103.86),
    '万象': (17.97, 102.63),
    '琅勃拉邦': (19.89, 102.13),
    '仰光': (16.87, 96.20),
    '曼德勒': (21.96, 96.09),
    '斯里巴加湾': (4.90, 114.94),
    // 南亚 & 中亚 & 中东
    '新德里': (28.61, 77.21),
    '孟买': (19.08, 72.88),
    '班加罗尔': (12.97, 77.59),
    '加尔各答': (22.57, 88.36),
    '加德满都': (27.72, 85.32),
    '科伦坡': (6.93, 79.86),
    '马累': (4.18, 73.51),
    '阿拉木图': (43.24, 76.89),
    '塔什干': (41.30, 69.24),
    '迪拜': (25.20, 55.27),
    '阿布扎比': (24.45, 54.38),
    '多哈': (25.29, 51.53),
    '利雅得': (24.71, 46.68),
    '伊斯坦布尔': (41.01, 28.98),
    '安塔利亚': (36.90, 30.71),
    '开罗': (30.04, 31.24),
    // 欧洲
    '伦敦': (51.51, -0.13),
    '爱丁堡': (55.95, -3.19),
    '曼彻斯特': (53.48, -2.24),
    '都柏林': (53.35, -6.26),
    '巴黎': (48.86, 2.35),
    '尼斯': (43.71, 7.26),
    '里昂': (45.76, 4.84),
    '马赛': (43.30, 5.37),
    '罗马': (41.90, 12.50),
    '米兰': (45.46, 9.19),
    '威尼斯': (45.44, 12.32),
    '佛罗伦萨': (43.77, 11.26),
    '那不勒斯': (40.85, 14.27),
    '巴塞罗那': (41.39, 2.17),
    '马德里': (40.42, -3.70),
    '塞维利亚': (37.39, -5.98),
    '里斯本': (38.72, -9.14),
    '柏林': (52.52, 13.40),
    '慕尼黑': (48.14, 11.58),
    '法兰克福': (50.11, 8.68),
    '汉堡': (53.55, 9.99),
    '阿姆斯特丹': (52.37, 4.90),
    '布鲁塞尔': (50.85, 4.35),
    '苏黎世': (47.38, 8.54),
    '日内瓦': (46.20, 6.14),
    '因特拉肯': (46.69, 7.86),
    '维也纳': (48.21, 16.37),
    '布拉格': (50.08, 14.44),
    '布达佩斯': (47.50, 19.04),
    '华沙': (52.23, 21.01),
    '雅典': (37.98, 23.73),
    '圣托里尼': (36.39, 25.46),
    '斯德哥尔摩': (59.33, 18.07),
    '哥本哈根': (55.68, 12.57),
    '奥斯陆': (59.91, 10.75),
    '赫尔辛基': (60.17, 24.94),
    '雷克雅未克': (64.15, -21.94),
    '莫斯科': (55.76, 37.62),
    '圣彼得堡': (59.93, 30.36),
    '海参崴': (43.12, 131.89),
    // 大洋洲
    '悉尼': (-33.87, 151.21),
    '墨尔本': (-37.81, 144.96),
    '布里斯班': (-27.47, 153.03),
    '黄金海岸': (-28.02, 153.40),
    '珀斯': (-31.95, 115.86),
    '阿德莱德': (-34.93, 138.60),
    '凯恩斯': (-16.92, 145.77),
    '奥克兰': (-36.85, 174.76),
    '皇后镇': (-45.03, 168.66),
    '基督城': (-43.53, 172.64),
    '惠灵顿': (-41.29, 174.78),
    // 美洲 & 非洲
    '纽约': (40.71, -74.01),
    '波士顿': (42.36, -71.06),
    '华盛顿': (38.91, -77.04),
    '迈阿密': (25.76, -80.19),
    '芝加哥': (41.88, -87.63),
    '休斯顿': (29.76, -95.37),
    '达拉斯': (32.78, -96.80),
    '丹佛': (39.74, -104.99),
    '西雅图': (47.61, -122.33),
    '旧金山': (37.77, -122.42),
    '洛杉矶': (34.05, -118.24),
    '圣地亚哥': (32.72, -117.16),
    '拉斯维加斯': (36.17, -115.14),
    '檀香山': (21.31, -157.86),
    '温哥华': (49.28, -123.12),
    '多伦多': (43.65, -79.38),
    '蒙特利尔': (45.50, -73.57),
    '卡尔加里': (51.05, -114.07),
    '墨西哥城': (19.43, -99.13),
    '坎昆': (21.16, -86.85),
    '圣保罗': (-23.55, -46.63),
    '里约热内卢': (-22.91, -43.17),
    '布宜诺斯艾利斯': (-34.60, -58.38),
    '利马': (-12.05, -77.04),
    '圣地亚哥(智利)': (-33.45, -70.67),
    '开普敦': (-33.92, 18.42),
    '约翰内斯堡': (-26.20, 28.05),
    '内罗毕': (-1.29, 36.82),
    '卡萨布兰卡': (33.57, -7.59),
  };

  /// 供离线地图查询兜底城市坐标（如台北、海外城市或“XX附近”）。
  static GeoPoint? fallbackCityPoint(String name) {
    final clean = name.endsWith('附近')
        ? name.substring(0, name.length - 2)
        : name;
    return _taiwanCities[clean] ?? _fallbackCities[clean];
  }

  static double _haversineKm(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const r = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static String? _nearestTaiwanCity(double lat, double lng) {
    String? best;
    var bestKm = double.infinity;
    for (final e in _taiwanCities.entries) {
      final km = _haversineKm(lat, lng, e.value.$1, e.value.$2);
      if (km < bestKm) {
        bestKm = km;
        best = e.key;
      }
    }
    return best;
  }

  /// 未命中中国 454 城边界（如海外或远海）时，按球面距离匹配最近城市：
  /// - ≤ 250 km：直接返回最近城市名；
  /// - 250 ~ 600 km：返回「城市名+附近」，避免生硬展示原始经纬度；
  /// - > 600 km（大洋深处等）：返回 null 由上层兜底。
  static String? _nearestFallbackCity(double lat, double lng) {
    String? best;
    var bestKm = double.infinity;
    for (final e in _taiwanCities.entries) {
      final km = _haversineKm(lat, lng, e.value.$1, e.value.$2);
      if (km < bestKm) {
        bestKm = km;
        best = e.key;
      }
    }
    for (final e in _fallbackCities.entries) {
      final km = _haversineKm(lat, lng, e.value.$1, e.value.$2);
      if (km < bestKm) {
        bestKm = km;
        best = e.key;
      }
    }
    if (best == null) return null;
    if (bestKm <= 250.0) return best;
    if (bestKm <= 600.0) return '$best附近';
    return null;
  }
}
