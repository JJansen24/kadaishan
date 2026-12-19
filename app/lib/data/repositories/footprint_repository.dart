import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';
import '../services/region_lookup.dart';
import 'media_repository.dart';

/// 一个地理聚合点（城市/地区）
class FootprintRegion {
  FootprintRegion({
    required this.name,
    required this.items,
    required this.captions,
    required this.photos,
    required this.videos,
    required this.coverItems,
    required this.firstVisit,
    required this.lastVisit,
  });

  final String name;
  final List<MediaItem> items;
  final Map<String, String> captions;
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
  bool hasMore = false;
  // 仅在本次会话中保留进度，坐标不写入磁盘。
  final _locations = <String, (double, double)?>{};

  void reset() {
    cancel();
    _locations.clear();
    hasMore = false;
  }

  /// 扫描相册，按地理位置聚合
  ///
  /// [scanLimit] 控制扫描上限，避免几十万张卡死。
  Future<List<FootprintRegion>> scan({
    int scanLimit = 3000,
    void Function(int done, int total)? onProgress,
  }) async {
    final run = ++_generation;
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
    );
    if (paths.isEmpty) return [];
    final path = paths.first;

    final processed = <String>{};
    final withLocation = <({MediaItem item, double lat, double lng})>[];
    final repo = MediaRepository();
    var page = 0;
    var scanned = 0;
    final count = await path.assetCountAsync;
    if (run != _generation) return [];
    hasMore = count > scanLimit;
    final total = math.min(count, scanLimit);

    while (scanned < total && run == _generation) {
      const size = 240;
      final list = await repo.readRound(
        filter: MediaFilter.all,
        sort: SortMode.newest,
        days: 0,
        limit: size,
        excluded: const {},
        ids: const [],
        offset: page * size,
      );
      final batch =
          list ??
          (await path.getAssetListPaged(
            page: page,
            size: size,
          )).map(MediaItem.fromAsset).toList();
      page++;
      if (run != _generation) return [];
      if (batch.isEmpty) {
        hasMore = false;
        break;
      }
      for (var i = 0; i < batch.length && scanned < total; i += 24) {
        if (run != _generation) return [];
        final slice = batch
            .skip(i)
            .take(math.min(24, total - scanned))
            .toList();
        String key(MediaItem a) => '${a.id}:${a.asset.modifiedDateSecond}';
        final missing = slice
            .where((a) => !_locations.containsKey(key(a)))
            .toList();
        if (missing.isNotEmpty) {
          final found = await _readLocations(
            missing.map((m) => m.asset).toList(),
          );
          if (run != _generation) return [];
          for (final item in missing) {
            _locations[key(item)] = found[item.id];
          }
        }
        for (final a in slice) {
          if (!processed.add(a.id)) continue;
          final point = _locations[key(a)];
          if (point != null &&
              point.$1.isFinite &&
              point.$2.isFinite &&
              point.$1.abs() <= 90 &&
              point.$2.abs() <= 180 &&
              (point.$1 != 0 || point.$2 != 0)) {
            withLocation.add((item: a, lat: point.$1, lng: point.$2));
          }
        }
        scanned += slice.length;
        if (scanned % 24 == 0) onProgress?.call(scanned, total);
      }
    }
    if (run != _generation) return [];
    onProgress?.call(scanned, total);

    final regions = await group(withLocation);
    if (!hasMore && run == _generation) _locations.clear();
    return regions;
  }

  Future<List<FootprintRegion>> group(
    List<({MediaItem item, double lat, double lng})> points,
  ) async {
    final names = await lookupRegions([for (final e in points) (e.lat, e.lng)]);
    final buckets = <String, List<MediaItem>>{};
    final captions = <String, String>{};
    for (var i = 0; i < points.length; i++) {
      final e = points[i];
      final city = _city(e.lat, e.lng);
      final name =
          names[i] ??
          city ??
          '${(e.lat * 2).round() / 2}°, ${(e.lng * 2).round() / 2}°';
      buckets.putIfAbsent(name, () => []).add(e.item);
      captions[e.item.id] = city ?? (names[i] ?? '${e.item.createdAt.year} 年');
    }
    final regions = <FootprintRegion>[];
    for (final bucket in buckets.entries) {
      final items = bucket.value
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
      regions.add(
        FootprintRegion(
          name: bucket.key,
          items: items,
          captions: {for (final m in items) m.id: captions[m.id]!},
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

  Future<Map<String, GeoPoint>> _readLocations(List<AssetEntity> batch) async {
    final found = <String, GeoPoint>{};
    if (Platform.isAndroid) {
      try {
        final rows = await const MethodChannel('cn.fanpian/round')
            .invokeMapMethod<String, List<Object?>>('locations', {
              'ids': {for (final a in batch) a.id: a.type == AssetType.video},
            });
        if (rows != null) {
          for (final entry in rows.entries) {
            found[entry.key] = (
              entry.value.first as double,
              entry.value.last as double,
            );
          }
          return found;
        }
      } on MissingPluginException {
        // 使用插件逐项读取
      } on PlatformException {
        // 兼容不提供原始文件描述符的系统
      }
    }
    for (final a in batch) {
      try {
        final ll = await a.latlngAsync();
        if (ll != null) found[a.id] = (ll.latitude, ll.longitude);
      } catch (_) {
        continue;
      }
    }
    return found;
  }

  /// 城市仅作封面提示，不参与省份归类。
  String? _city(double lat, double lng) {
    const cities = <String, (double, double, double)>{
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
    return best;
  }
}
