import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef GeoPoint = (double, double);
typedef _Edge = ({String name, int x1, int y1, int x2, int y2});
typedef _Bands = Map<int, List<_Edge>>;
typedef _CityEdge = ({
  String province,
  String city,
  int x1,
  int y1,
  int x2,
  int y2,
});
typedef _CityBands = Map<int, List<_CityEdge>>;

class _RegionIndex {
  const _RegionIndex({required this.bands, required this.taiwanRings});
  final _Bands bands;
  final List<Int32List> taiwanRings;
}

class _CityRings {
  const _CityRings({
    required this.province,
    required this.city,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
    required this.rings,
  });

  final String province;
  final String city;
  final int minX;
  final int minY;
  final int maxX;
  final int maxY;
  final List<Int32List> rings;
}

class _PlacesIndex {
  const _PlacesIndex({
    required this.byProvince,
    required this.allCities,
    required this.citiesByProvince,
    required this.allCityRings,
  });

  final Map<String, _Bands> byProvince;
  final _CityBands allCities;
  final Map<String, List<_CityRings>> citiesByProvince;
  final List<_CityRings> allCityRings;
}

// ---------------- WGS-84 → GCJ-02 坐标系精确纠偏 ----------------

const double _krassovskyA = 6378245.0;
const double _krassovskyEe = 0.00669342162296594323;

/// 判断坐标是否位于需要 GCJ-02 纠偏的中国范围（海外旅行坐标原样保留 WGS-84）。
bool isInChinaGcj02Area(double lat, double lng) {
  return lng >= 72.004 && lng <= 137.8347 && lat >= 0.8293 && lat <= 55.8271;
}

double _transformLat(double x, double y) {
  var ret =
      -100.0 +
      2.0 * x +
      3.0 * y +
      0.2 * y * y +
      0.1 * x * y +
      0.2 * math.sqrt(x.abs());
  ret +=
      (20.0 * math.sin(6.0 * x * math.pi) +
          20.0 * math.sin(2.0 * x * math.pi)) *
      2.0 /
      3.0;
  ret +=
      (20.0 * math.sin(y * math.pi) + 40.0 * math.sin(y / 3.0 * math.pi)) *
      2.0 /
      3.0;
  ret +=
      (160.0 * math.sin(y / 12.0 * math.pi) +
          320.0 * math.sin(y * math.pi / 30.0)) *
      2.0 /
      3.0;
  return ret;
}

double _transformLng(double x, double y) {
  var ret =
      300.0 +
      x +
      2.0 * y +
      0.1 * x * x +
      0.1 * x * y +
      0.1 * math.sqrt(x.abs());
  ret +=
      (20.0 * math.sin(6.0 * x * math.pi) +
          20.0 * math.sin(2.0 * x * math.pi)) *
      2.0 /
      3.0;
  ret +=
      (20.0 * math.sin(x * math.pi) + 40.0 * math.sin(x / 3.0 * math.pi)) *
      2.0 /
      3.0;
  ret +=
      (150.0 * math.sin(x / 12.0 * math.pi) +
          300.0 * math.sin(x / 30.0 * math.pi)) *
      2.0 /
      3.0;
  return ret;
}

/// 将相机 EXIF / GPS 硬件输出的 WGS-84 经纬度精确转换至 GCJ-02，
/// 以与国内高德底图及阿里 GeoAtlas 离线行政边界严丝合缝对齐（海外保持 WGS-84）。
GeoPoint wgs84ToGcj02(double lat, double lng) {
  if (!isInChinaGcj02Area(lat, lng)) return (lat, lng);
  final dLatRaw = _transformLat(lng - 105.0, lat - 35.0);
  final dLngRaw = _transformLng(lng - 105.0, lat - 35.0);
  final radLat = lat / 180.0 * math.pi;
  var magic = math.sin(radLat);
  magic = 1 - _krassovskyEe * magic * magic;
  final sqrtMagic = math.sqrt(magic);
  final dLat =
      (dLatRaw * 180.0) /
      ((_krassovskyA * (1 - _krassovskyEe)) / (magic * sqrtMagic) * math.pi);
  final dLng =
      (dLngRaw * 180.0) /
      (_krassovskyA / sqrtMagic * math.cos(radLat) * math.pi);
  return (lat + dLat, lng + dLng);
}

// 经纬度存为万分之一度。每 0.1 度纬度只检查可能相交的边。
const _step = 1000;

/// 近岸/海岛/行政边界抽稀缝隙的最大吸附距离（公里）。
/// 50 km 足以覆盖沿海海滩、海湾、离岸岛屿与边界抽稀误差，且不会误吸邻国大城市。
const _kMaxCoastalSnapKm = 50.0;

/// 已知省份内部发生两市抽稀缝隙时，省内最近城市的兜底搜索上限（公里）。
const _kMaxInProvinceSnapKm = 60.0;

Future<_RegionIndex>? _prepared;

Future<_RegionIndex> _prepare() async {
  final json = await rootBundle.loadString('assets/regions.json');
  return compute(_decodeRegions, json);
}

_RegionIndex _decodeRegions(String source) {
  final raw = jsonDecode(source) as Map<String, dynamic>;
  final taiwanRings = <Int32List>[];
  final taiwanRaw = raw['台湾'];
  if (taiwanRaw is List) {
    for (final ring in taiwanRaw) {
      final list = Int32List.fromList(List<int>.from(ring as List));
      if (list.length >= 10) taiwanRings.add(list);
    }
  }
  return _RegionIndex(bands: _buildBands(raw), taiwanRings: taiwanRings);
}

_Bands _buildBands(Map<String, dynamic> raw) {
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
/// 传入原始 GPS (WGS-84) 坐标，自动纠偏至与离线边界一致的 GCJ-02 后匹配。
Future<List<String?>> lookupRegions(List<GeoPoint> points) async {
  if (points.isEmpty) return [];
  final regions = await (_prepared ??= _prepare());
  final cache = <GeoPoint, String?>{};
  return [
    for (final p in points)
      cache[p] ??= _find(regions.bands, wgs84ToGcj02(p.$1, p.$2)),
  ];
}

String? _find(_Bands bands, GeoPoint point) {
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

({String province, String city})? _findAnyCity(
  _CityBands bands,
  GeoPoint point,
) {
  final x = point.$2 * 10000, y = point.$1 * 10000;
  final edges = bands[y ~/ _step];
  if (edges == null) return null;
  final inside = <(String, String)>{};
  for (final e in edges) {
    if ((e.y1 > y) != (e.y2 > y) &&
        x < e.x1 + (e.x2 - e.x1) * (y - e.y1) / (e.y2 - e.y1)) {
      final key = (e.province, e.city);
      if (!inside.remove(key)) inside.add(key);
    }
  }
  final hit = inside.firstOrNull;
  return hit == null ? null : (province: hit.$1, city: hit.$2);
}

Future<_PlacesIndex>? _places;

_PlacesIndex _decodePlaces(String source) {
  final areas = jsonDecode(source) as Map<String, dynamic>;
  final byProvince = <String, _Bands>{};
  final allCities = _CityBands();
  final citiesByProvince = <String, List<_CityRings>>{};
  final allCityRings = <_CityRings>[];

  for (final areaEntry in areas.entries) {
    final prov = areaEntry.key;
    final cityMap = areaEntry.value as Map<String, dynamic>;
    final provBands = <int, List<_Edge>>{};
    final provCities = <_CityRings>[];

    for (final cityEntry in cityMap.entries) {
      final city = cityEntry.key;
      final rawRings = cityEntry.value as List;
      final rings = <Int32List>[];
      var minX = 1 << 30, minY = 1 << 30;
      var maxX = -(1 << 30), maxY = -(1 << 30);

      for (final rawRing in rawRings) {
        final r = Int32List.fromList(List<int>.from(rawRing as List));
        if (r.length < 10) continue;
        rings.add(r);
        if (r[0] < minX) minX = r[0];
        if (r[1] < minY) minY = r[1];
        if (r[2] > maxX) maxX = r[2];
        if (r[3] > maxY) maxY = r[3];

        for (var i = 6; i < r.length; i += 2) {
          final y1 = r[i - 1], y2 = r[i + 1];
          if (y1 == y2) continue;
          final x1 = r[i - 2], x2 = r[i];
          final edge = (name: city, x1: x1, y1: y1, x2: x2, y2: y2);
          final cityEdge = (
            province: prov,
            city: city,
            x1: x1,
            y1: y1,
            x2: x2,
            y2: y2,
          );
          final first = (y1 < y2 ? y1 : y2) ~/ _step;
          final last = (y1 < y2 ? y2 : y1) ~/ _step;
          for (var band = first; band <= last; band++) {
            (provBands[band] ??= []).add(edge);
            (allCities[band] ??= []).add(cityEdge);
          }
        }
      }

      if (rings.isNotEmpty) {
        final entry = _CityRings(
          province: prov,
          city: city,
          minX: minX,
          minY: minY,
          maxX: maxX,
          maxY: maxY,
          rings: rings,
        );
        provCities.add(entry);
        allCityRings.add(entry);
      }
    }

    byProvince[prov] = provBands;
    citiesByProvince[prov] = provCities;
  }

  return _PlacesIndex(
    byProvince: byProvince,
    allCities: allCities,
    citiesByProvince: citiesByProvince,
    allCityRings: allCityRings,
  );
}

Future<_PlacesIndex> _loadPlaces() async {
  final source = await rootBundle.loadString('assets/places.json');
  return compute(_decodePlaces, source);
}

double _bboxDistKm(
  int minX,
  int minY,
  int maxX,
  int maxY,
  double lat,
  double lng,
  double cosLat,
) {
  final minLng = minX / 10000.0;
  final maxLng = maxX / 10000.0;
  final minLat = minY / 10000.0;
  final maxLat = maxY / 10000.0;
  final dx = lng < minLng
      ? (minLng - lng) * cosLat
      : (lng > maxLng ? (lng - maxLng) * cosLat : 0.0);
  final dy = lat < minLat
      ? (minLat - lat)
      : (lat > maxLat ? (lat - maxLat) : 0.0);
  return math.sqrt(dx * dx + dy * dy) * 111.32;
}

double _minDistToRingsKm(
  List<Int32List> rings,
  double lat,
  double lng,
  double cosLat,
  double limitKm,
) {
  var best = limitKm;
  for (final r in rings) {
    if (_bboxDistKm(r[0], r[1], r[2], r[3], lat, lng, cosLat) >= best) {
      continue;
    }
    for (var i = 6; i < r.length; i += 2) {
      final x1 = r[i - 2] / 10000.0;
      final y1 = r[i - 1] / 10000.0;
      final x2 = r[i] / 10000.0;
      final y2 = r[i + 1] / 10000.0;
      final dx = (x2 - x1) * cosLat;
      final dy = y2 - y1;
      final px = (lng - x1) * cosLat;
      final py = lat - y1;
      final len2 = dx * dx + dy * dy;
      final t = len2 <= 0 ? 0.0 : ((px * dx + py * dy) / len2).clamp(0.0, 1.0);
      final rx = px - t * dx;
      final ry = py - t * dy;
      final km = math.sqrt(rx * rx + ry * ry) * 111.32;
      if (km < best) best = km;
    }
  }
  return best;
}

_CityRings? _nearestCity(
  List<_CityRings> candidates,
  double lat,
  double lng,
  double maxKm, {
  void Function(double bestKm)? onDistance,
}) {
  final cosLat = math.cos(lat * math.pi / 180.0);
  var bestKm = maxKm;
  _CityRings? best;
  for (final city in candidates) {
    if (_bboxDistKm(
          city.minX,
          city.minY,
          city.maxX,
          city.maxY,
          lat,
          lng,
          cosLat,
        ) >=
        bestKm) {
      continue;
    }
    final d = _minDistToRingsKm(city.rings, lat, lng, cosLat, bestKm);
    if (d < bestKm) {
      bestKm = d;
      best = city;
    }
  }
  onDistance?.call(bestKm);
  return best;
}

bool _isInChinaExtendedBox(GeoPoint p) =>
    p.$1 >= 1.5 && p.$1 <= 56.5 && p.$2 >= 70.5 && p.$2 <= 138.5;

/// 四级离线行政区精准查询（零网络）：
/// 1. 省界精准命中 + 省内精确查市（若落省内两市抽稀缝隙则吸附省内最近城市）；
/// 2. 若省界抽稀漏判（如海湾/港湾/岛屿），直接反查全量 454 城精确多边形并恢复省+市；
/// 3. 若点位于海岸沙滩/近海岛屿/边界外围（≤ 50 km），按多边形边界最短距离吸附至最近城市；
/// 4. 超出中国及近海范围返回 `(area: null, city: null)` 交由全球最近城市表兜底。
Future<List<({String? area, String? city})>> lookupPlaces(
  List<GeoPoint> points,
) async {
  if (points.isEmpty) return [];
  final regions = await (_prepared ??= _prepare());
  final places = await (_places ??= _loadPlaces());
  final cache = <GeoPoint, ({String? area, String? city})>{};

  ({String? area, String? city}) resolve(GeoPoint raw) {
    final gcj = wgs84ToGcj02(raw.$1, raw.$2);

    // L1: 省界精准命中
    final area = _find(regions.bands, gcj);
    if (area != null) {
      final bands = places.byProvince[area];
      var city = bands == null ? null : _find(bands, gcj);
      if (city == null) {
        final provCities = places.citiesByProvince[area];
        if (provCities != null && provCities.isNotEmpty) {
          city = _nearestCity(
            provCities,
            gcj.$1,
            gcj.$2,
            _kMaxInProvinceSnapKm,
          )?.city;
        }
      }
      return (area: area, city: city);
    }

    if (!_isInChinaExtendedBox(gcj)) {
      return (area: null, city: null);
    }

    // L2: 省界抽稀漏判（常见于泉州湾、大亚湾、珠海、厦门、舟山、三亚、维港等沿海地带）
    // 直接全量反查 454 城精确边界，同时还原省份与城市。
    final exactCity = _findAnyCity(places.allCities, gcj);
    if (exactCity != null) {
      return (area: exactCity.province, city: exactCity.city);
    }

    // L3: 近岸海滩、海岛、跨海大桥等（多边形边界 50 km 以内）按真实边界最短距离吸附。
    var bestCityKm = _kMaxCoastalSnapKm;
    final nearestCity = _nearestCity(
      places.allCityRings,
      gcj.$1,
      gcj.$2,
      _kMaxCoastalSnapKm,
      onDistance: (km) => bestCityKm = km,
    );
    final cosLat = math.cos(gcj.$1 * math.pi / 180.0);
    final taiwanKm = regions.taiwanRings.isEmpty
        ? _kMaxCoastalSnapKm
        : _minDistToRingsKm(
            regions.taiwanRings,
            gcj.$1,
            gcj.$2,
            cosLat,
            bestCityKm,
          );
    if (taiwanKm < bestCityKm) {
      return (area: '台湾', city: null);
    }
    if (nearestCity != null) {
      return (area: nearestCity.province, city: nearestCity.city);
    }

    return (area: null, city: null);
  }

  return [for (final p in points) cache[p] ??= resolve(p)];
}

// ---------------- 离线矢量足迹地图投影与几何索引 ----------------

const double mapWorldWidth = 1000.0;
const _minLng = 71.0;
const _maxLng = 138.0;
const _maxLat = 55.5;
const _minLat = 15.0;

double _mercatorX(double lng) => (lng + 180.0) / 360.0;

double _mercatorY(double lat) {
  final rad = lat.clamp(-85.0, 85.0) * math.pi / 180.0;
  return (1.0 - math.log(math.tan(rad) + 1.0 / math.cos(rad)) / math.pi) / 2.0;
}

final double _mx0 = _mercatorX(_minLng);
final double _mxScale = mapWorldWidth / (_mercatorX(_maxLng) - _mx0);
final double _my0 = _mercatorY(_maxLat);
final double mapWorldHeight = (_mercatorY(_minLat) - _my0) * _mxScale;

/// 将 WGS/GeoAtlas 经纬度等比投影到逻辑地图画布坐标。
Offset projectGeoToMap(double lat, double lng) =>
    Offset((_mercatorX(lng) - _mx0) * _mxScale, (_mercatorY(lat) - _my0) * _mxScale);

/// 将逻辑地图画布坐标反投影回精准经纬度 (lat, lng)。
GeoPoint unprojectMapToGeo(Offset p) {
  final mx = p.dx / _mxScale + _mx0;
  final my = p.dy / _mxScale + _my0;
  final lng = mx * 360.0 - 180.0;
  final n = math.pi * (1.0 - 2.0 * my);
  final lat = math.atan((math.exp(n) - math.exp(-n)) * 0.5) * 180.0 / math.pi;
  return (lat, lng);
}

typedef GeoBounds = ({double south, double north, double west, double east});

/// 单个行政区（省或市/州/区县）的矢量几何，已投影到地图画布坐标系。
class MapPolygonShape {
  const MapPolygonShape({
    required this.name,
    required this.province,
    required this.rings,
    required this.bounds,
    required this.anchor,
    required this.geoBounds,
    required this.geoAnchor,
    required this.areaScore,
  });

  final String name;
  final String province;

  /// 每个元素为一个闭合环的交错 [x0, y0, x1, y1, ...] 顶点表。
  final List<Float32List> rings;

  /// 完整外接框（用于离线视口裁剪与飞跃缩放适配）。
  final Rect bounds;

  /// 保证落在最大主陆地环内部的离线画布锚点。
  final Offset anchor;

  /// 主陆地地理外接框（用于在线地图 CameraFit 精准飞跃）。
  final GeoBounds geoBounds;

  /// 保证落在最大主陆地环内部的精准经纬度锚点 (lat, lng)。
  final GeoPoint geoAnchor;

  /// 最大环面积指标，用于标注防重叠时的优先级排序。
  final double areaScore;
}

/// 全量离线矢量地图集：34 个省级行政区 + 454 个地级市/自治州/区县。
class MapAtlas {
  const MapAtlas({
    required this.provinces,
    required this.citiesByProvince,
  });

  final Map<String, MapPolygonShape> provinces;
  final Map<String, Map<String, MapPolygonShape>> citiesByProvince;

  MapPolygonShape? cityOf(String province, String city) =>
      citiesByProvince[province]?[city];
}

Future<MapAtlas>? _atlasFuture;
MapAtlas? _atlasCache;

/// 若离线地图集已完成解析，立即可同步获取，避免二次切换闪烁加载态。
MapAtlas? get cachedMapAtlas => _atlasCache;

/// 懒加载并缓存离线矢量地图集（仅切到地图模式时解析一次）。
Future<MapAtlas> loadMapAtlas() => _atlasFuture ??= _buildAtlasAsync();

Future<MapAtlas> _buildAtlasAsync() async {
  final sources = await Future.wait([
    rootBundle.loadString('assets/regions.json'),
    rootBundle.loadString('assets/places.json'),
  ]);
  final atlas = await compute(_parseAtlas, (sources[0], sources[1]));
  _atlasCache = atlas;
  return atlas;
}

MapAtlas _parseAtlas((String, String) sources) {
  final regionRaw = jsonDecode(sources.$1) as Map<String, dynamic>;
  final placeRaw = jsonDecode(sources.$2) as Map<String, dynamic>;

  final provinces = <String, MapPolygonShape>{};
  for (final entry in regionRaw.entries) {
    final shape = _buildShape(entry.key, entry.key, entry.value as List);
    if (shape != null) provinces[entry.key] = shape;
  }

  final citiesByProvince = <String, Map<String, MapPolygonShape>>{};
  for (final prov in placeRaw.entries) {
    final map = <String, MapPolygonShape>{};
    final children = prov.value as Map<String, dynamic>;
    for (final entry in children.entries) {
      final shape = _buildShape(entry.key, prov.key, entry.value as List);
      if (shape != null) map[entry.key] = shape;
    }
    citiesByProvince[prov.key] = map;
  }

  return MapAtlas(provinces: provinces, citiesByProvince: citiesByProvince);
}

MapPolygonShape? _buildShape(String name, String province, List rawRings) {
  final rings = <Float32List>[];
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;

  Float32List? bestRing;
  var bestArea = -1.0;
  var bestMinX = 0.0, bestMaxX = 0.0, bestMinY = 0.0, bestMaxY = 0.0;

  for (final item in rawRings) {
    final r = item as List;
    final count = (r.length - 4) ~/ 2;
    if (count < 3) continue;
    final pts = Float32List(count * 2);
    var rMinX = double.infinity;
    var rMinY = double.infinity;
    var rMaxX = double.negativeInfinity;
    var rMaxY = double.negativeInfinity;
    var area2 = 0.0;
    double prevX = 0, prevY = 0;

    for (var i = 0; i < count; i++) {
      final lng = (r[4 + i * 2] as num).toDouble() / 10000.0;
      final lat = (r[5 + i * 2] as num).toDouble() / 10000.0;
      final p = projectGeoToMap(lat, lng);
      pts[i * 2] = p.dx;
      pts[i * 2 + 1] = p.dy;
      if (p.dx < rMinX) rMinX = p.dx;
      if (p.dx > rMaxX) rMaxX = p.dx;
      if (p.dy < rMinY) rMinY = p.dy;
      if (p.dy > rMaxY) rMaxY = p.dy;
      if (i > 0) area2 += prevX * p.dy - p.dx * prevY;
      prevX = p.dx;
      prevY = p.dy;
    }
    area2 += prevX * pts[1] - pts[0] * prevY;
    final area = area2.abs() * 0.5;
    rings.add(pts);

    if (rMinX < minX) minX = rMinX;
    if (rMaxX > maxX) maxX = rMaxX;
    if (rMinY < minY) minY = rMinY;
    if (rMaxY > maxY) maxY = rMaxY;

    if (area > bestArea) {
      bestArea = area;
      bestRing = pts;
      bestMinX = rMinX;
      bestMaxX = rMaxX;
      bestMinY = rMinY;
      bestMaxY = rMaxY;
    }
  }

  if (rings.isEmpty || bestRing == null) return null;

  // 在最大主陆地环内沿 3 条水平扫描线取最长内部线段中点，确保锚点落在陆地上。
  Offset anchor = Offset((bestMinX + bestMaxX) * 0.5, (bestMinY + bestMaxY) * 0.5);
  var bestSpan = -1.0;
  for (final factor in const [0.5, 0.4, 0.6]) {
    final y = bestMinY + (bestMaxY - bestMinY) * factor;
    final xs = <double>[];
    final n = bestRing.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final j = (i + 1) % n;
      final x1 = bestRing[i * 2], y1 = bestRing[i * 2 + 1];
      final x2 = bestRing[j * 2], y2 = bestRing[j * 2 + 1];
      if ((y1 > y) != (y2 > y)) {
        xs.add(x1 + (x2 - x1) * (y - y1) / (y2 - y1));
      }
    }
    if (xs.length < 2) continue;
    xs.sort();
    for (var k = 0; k + 1 < xs.length; k += 2) {
      final span = xs[k + 1] - xs[k];
      if (span > bestSpan) {
        bestSpan = span;
        anchor = Offset((xs[k] + xs[k + 1]) * 0.5, y);
      }
    }
  }

  // 飞跃缩放以主陆地为主，避免偏远离岸小岛把镜头拉太远。
  final mainSpanX = bestMaxX - bestMinX;
  final fullSpanX = maxX - minX;
  final bounds = fullSpanX > mainSpanX * 1.8 && mainSpanX > 1
      ? Rect.fromLTRB(bestMinX, bestMinY, bestMaxX, bestMaxY)
      : Rect.fromLTRB(minX, minY, maxX, maxY);

  final nw = unprojectMapToGeo(bounds.topLeft);
  final se = unprojectMapToGeo(bounds.bottomRight);
  return MapPolygonShape(
    name: name,
    province: province,
    rings: rings,
    bounds: bounds,
    anchor: anchor,
    geoBounds: (south: se.$1, north: nw.$1, west: nw.$2, east: se.$2),
    geoAnchor: unprojectMapToGeo(anchor),
    areaScore: bestArea,
  );
}
