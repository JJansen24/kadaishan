import 'dart:math' as math;

import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';

/// 一个地理聚合点（城市/地区）
class FootprintRegion {
  FootprintRegion({
    required this.name,
    required this.lat,
    required this.lng,
    required this.photos,
    required this.videos,
    required this.coverItems,
    required this.firstVisit,
    required this.lastVisit,
  });

  final String name;
  final double lat;
  final double lng;
  final int photos;
  final int videos;
  final List<MediaItem> coverItems;
  final DateTime firstVisit;
  final DateTime lastVisit;

  int get total => photos + videos;
}

/// 足迹聚合器
///
/// Android 上读取照片 GPS 需要 ACCESS_MEDIA_LOCATION 权限，
/// 且仅 Android 10+ 支持。取不到位置的照片不参与聚合。
class FootprintRepository {
  int _generation = 0;
  void cancel() => _generation++;
  // 仅在本次扫描中保留进度，坐标不写入磁盘。
  final _locations = <String, (double, double)?>{};

  /// 聚合半径（度）。约 0.5° ≈ 55km，够用来把同一城市的照片归到一起。
  static const _clusterRadius = 0.5;

  /// 扫描相册，按地理位置聚合
  ///
  /// [scanLimit] 控制扫描上限，避免几十万张卡死。
  Future<List<FootprintRegion>> scan({
    int scanLimit = 3000,
    void Function(int done, int total)? onProgress,
  }) async {
    final run = ++_generation;
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.image,
      onlyAll: true,
    );
    if (paths.isEmpty) return [];
    final path = paths.first;

    final withLocation = <({MediaItem item, double lat, double lng})>[];
    var page = 0;
    var scanned = 0;
    final total = math.min(await path.assetCountAsync, scanLimit);

    while (scanned < total && run == _generation) {
      final batch = await path.getAssetListPaged(page: page++, size: 120);
      if (batch.isEmpty) break;
      for (var i = 0; i < batch.length && scanned < total; i += 3) {
        if (run != _generation) return [];
        final slice = batch.skip(i).take(math.min(3, total - scanned));
        await Future.wait(
          slice.map((a) async {
            final key = '${a.id}:${a.modifiedDateSecond}';
            final point = _locations.containsKey(key)
                ? _locations[key]
                : await _readLatLng(a);
            if (run != _generation) return;
            _locations[key] = point;
            if (point != null) {
              withLocation.add((
                item: MediaItem.fromAsset(a),
                lat: point.$1,
                lng: point.$2,
              ));
            }
          }),
        );
        if (run != _generation) return [];
        scanned += slice.length;
        if (scanned % 24 == 0) onProgress?.call(scanned, total);
      }
    }
    if (run != _generation) return [];
    _locations.clear();
    onProgress?.call(scanned, total);

    if (withLocation.isEmpty) return [];

    // 简单网格聚类：按 0.5° 取整分组
    final buckets =
        <String, List<({MediaItem item, double lat, double lng})>>{};
    for (final e in withLocation) {
      final key =
          '${(e.lat / _clusterRadius).round()}_${(e.lng / _clusterRadius).round()}';
      buckets.putIfAbsent(key, () => []).add(e);
    }

    final regions = <FootprintRegion>[];
    for (final entry in buckets.entries) {
      final list = entry.value;
      if (list.length < 2) continue; // 只有一张的忽略，避免地图全是散点

      var latSum = 0.0;
      var lngSum = 0.0;
      var photos = 0;
      var videos = 0;
      DateTime? first;
      DateTime? last;

      for (final e in list) {
        latSum += e.lat;
        lngSum += e.lng;
        if (e.item.isVideo) {
          videos++;
        } else {
          photos++;
        }
        final t = e.item.createdAt;
        if (first == null || t.isBefore(first)) first = t;
        if (last == null || t.isAfter(last)) last = t;
      }

      // 封面：取最近 3 张
      final sorted = List.of(list)
        ..sort((a, b) => b.item.createdAt.compareTo(a.item.createdAt));
      final covers = sorted.take(3).map((e) => e.item).toList();

      regions.add(
        FootprintRegion(
          name: _nameFor(latSum / list.length, lngSum / list.length),
          lat: latSum / list.length,
          lng: lngSum / list.length,
          photos: photos,
          videos: videos,
          coverItems: covers,
          firstVisit: first ?? DateTime.now(),
          lastVisit: last ?? DateTime.now(),
        ),
      );
    }

    // 按最近访问时间倒序
    regions.sort((a, b) => b.lastVisit.compareTo(a.lastVisit));
    return regions;
  }

  /// 读取照片 EXIF 里的 GPS 坐标
  Future<(double, double)?> _readLatLng(AssetEntity a) async {
    if (a.type != AssetType.image) return null;
    try {
      final latLng = await a.latlngAsync();
      if (latLng == null) return null;
      return (latLng.latitude, latLng.longitude);
    } catch (_) {
      return null;
    }
  }

  /// 粗粒度的地区命名
  ///
  /// 离线 App 不能调逆地理编码服务，这里用经纬度粗略划分，
  /// 真实项目可接本地行政区划数据表。
  String _nameFor(double lat, double lng) {
    // 中国主要城市粗略边界
    const cities = <String, (double, double, double)>{
      // name: (lat, lng, 半径度)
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

    String? best;
    var bestDist = double.infinity;
    for (final e in cities.entries) {
      final (clat, clng, r) = e.value;
      final d = math.sqrt(math.pow(lat - clat, 2) + math.pow(lng - clng, 2));
      if (d < r && d < bestDist) {
        bestDist = d;
        best = e.key;
      }
    }
    if (best != null) return best;

    // 兜底：给个方位描述
    if (lat >= 18 && lat <= 54 && lng >= 73 && lng <= 135) {
      return '北纬 ${lat.toStringAsFixed(1)}°';
    }
    return '${lat.toStringAsFixed(1)}°, ${lng.toStringAsFixed(1)}°';
  }
}
