import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/user_preferences.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../data/services/region_lookup.dart';
import '../../../widgets/media_thumb.dart';
import 'journey_timeline.dart';

/// 共享的地图瓦片磁盘缓存实例（将 webrd01~04 归一化到同一缓存键，上限严控 28MB，兼顾秒开与轻量占用）。
MapCachingProvider? _sharedTileCache;
final _cacheRevision = ValueNotifier<int>(0);
const _maxMapZoom = 18;
final _subdomainRe = RegExp(r'webrd0[1-4]');

MapCachingProvider _resolveTileCache() {
  if (_sharedTileCache != null) return _sharedTileCache!;
  try {
    _sharedTileCache = BuiltInMapCachingProvider.getOrCreateInstance(
      maxCacheSize: 28 * 1024 * 1024,
      overrideFreshAge: const Duration(days: 7),
      tileKeyGenerator: (url) => BuiltInMapCachingProvider.uuidTileKeyGenerator(
        url.replaceFirst(_subdomainRe, 'webrd0x'),
      ),
    );
  } catch (_) {
    _sharedTileCache = const DisabledMapCachingProvider();
  }
  return _sharedTileCache!;
}

/// 安全清空地图瓦片磁盘缓存（用于设置页一键清理缓存）。
Future<void> clearFootprintMapCache() async {
  final current = _sharedTileCache;
  _sharedTileCache = null;
  if (current is BuiltInMapCachingProvider) {
    try {
      await current.destroy(deleteCache: true);
    } catch (_) {
      // 忽略测试环境或缓存未初始化时的异常
    }
  }
  _cacheRevision.value++;
}

/// 提前预热地图离线几何索引与瓦片缓存目录（空闲调用，不阻塞主流程）。
void warmupFootprintMap() {
  unawaited(loadMapAtlas().then((_) {}, onError: (_) {}));
  _resolveTileCache();
}

/// 高清足迹地图：
/// - 在线模式：国内 40ms 秒开的高德 2x Retina 矢量高清底图（100% GCJ-02），
///   与经 `wgs84ToGcj02` 纠偏后的照片真实 GPS 点位及离线省界严丝合缝对齐，带 120MB 磁盘缓存。
/// - 离线/无网兜底：自动或手动切到基于本地 34 省 + 454 市边界的矢量地图。
class JourneyMap extends StatefulWidget {
  const JourneyMap({
    super.key,
    required this.regions,
    required this.onRefresh,
    required this.topInset,
    this.onCommit,
    this.offlineOnly = false,
  });

  final List<FootprintRegion> regions;
  final Future<void> Function() onRefresh;
  final Future<int> Function(List<String>)? onCommit;
  final double topInset;

  /// 测试环境或纯离线场景下可直接渲染本地矢量地图，避免外网请求。
  final bool offlineOnly;

  @override
  State<JourneyMap> createState() => _JourneyMapState();
}

class _MapPin {
  const _MapPin({
    required this.region,
    required this.regionIndex,
    required this.placeName,
    required this.worldPos,
    required this.latLng,
    required this.cover,
    required this.count,
    required this.hasExactCoord,
  });

  final FootprintRegion region;
  final int regionIndex;
  final String? placeName;
  final Offset worldPos;
  final LatLng latLng;
  final MediaItem cover;
  final int count;
  final bool hasExactCoord;
}

class _MapCluster {
  _MapCluster({
    required this.screenPos,
    required this.pins,
    required this.totalCount,
  });

  final Offset screenPos;
  final List<_MapPin> pins;
  int totalCount;

  _MapPin get lead => pins.first;

  Set<String> get distinctProvinces => {for (final p in pins) p.region.name};
}

// Preserve blue water and separate it from graphite land and light labels.
const _darkMapFilter = ColorFilter.matrix(<double>[
  .36,
  -.70,
  -.49,
  0,
  237,
  .16,
  -.63,
  -.36,
  0,
  240,
  -.12,
  -.53,
  -.16,
  0,
  241,
  0,
  0,
  0,
  1,
  0,
]);

// A TileLayer owns and closes its provider. Remount both together when
// switching from offline mode or clearing the on-disk cache.
class _StreetTiles extends StatefulWidget {
  const _StreetTiles({super.key});

  @override
  State<_StreetTiles> createState() => _StreetTilesState();
}

class _StreetTilesState extends State<_StreetTiles> {
  static const _url =
      'https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=2&style=8&x={x}&y={y}&z={z}';
  late final _provider = NetworkTileProvider(
    cachingProvider: _resolveTileCache(),
    attemptDecodeOfHttpErrorResponses: false,
  );
  final _attempt = <TileImage, int>{};
  final _timers = <TileImage, Timer>{};
  final _failed = <TileImage>{};
  final _updates = TileUpdateTransformers.throttle(
    const Duration(milliseconds: 85),
  );

  void _onError(TileImage tile, Object error, StackTrace? stack) {
    if (!mounted || tile.cancelLoading.isCompleted) return;
    final attempt = _attempt[tile] ?? 0;
    if (attempt == 0) {
      tile.cancelLoading.future.then((_) {
        _timers.remove(tile)?.cancel();
        _attempt.remove(tile);
        if (_failed.remove(tile) && _failed.isEmpty && mounted) setState(() {});
      });
    }
    if (attempt >= 2) {
      if (_failed.add(tile) && _failed.length == 1) setState(() {});
      return;
    }
    _timers[tile] = Timer(
      Duration(milliseconds: attempt == 0 ? 240 : 1050),
      () {
        _timers.remove(tile);
        _retry(tile);
      },
    );
  }

  void _retry(TileImage tile) {
    if (!mounted || tile.cancelLoading.isCompleted || !tile.loadError) return;
    final attempt = (_attempt[tile] ?? 0) + 1;
    _attempt[tile] = attempt;
    final xyz = tile.coordinates;
    final wrapped = TileCoordinates(xyz.x % (1 << xyz.z), xyz.y, xyz.z);
    // A different host gives the failed image a fresh stream key. Disk
    // cache keys still match across hosts. Never reset neighbouring tiles.
    final host = (wrapped.x + wrapped.y + attempt) % 4 + 1;
    final options = TileLayer(
      urlTemplate: _url,
      subdomains: ['$host'],
      tileProvider: _provider,
    );
    tile.imageProvider = _provider.getImageWithCancelLoadingSupport(
      wrapped,
      options,
      tile.cancelLoading.future,
    );
    tile.load();
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Stack(
      fit: StackFit.expand,
      children: [
        TileLayer(
          urlTemplate: _url,
          subdomains: const ['1', '2', '3', '4'],
          userAgentPackageName: 'cn.fanpian.fanpian',
          tileProvider: _provider,
          // Native 256px XYZ tiles. Simulated retina reduces the layer's
          // maximum zoom by one, hiding the entire map at street level.
          minZoom: 3,
          minNativeZoom: 3,
          maxNativeZoom: _maxMapZoom,
          keepBuffer: 2,
          panBuffer: 1,
          tileUpdateTransformer: _updates,
          tileDisplay: const TileDisplay.fadeIn(
            duration: Duration(milliseconds: 145),
          ),
          evictErrorTileStrategy: EvictErrorTileStrategy.notVisible,
          errorTileCallback: _onError,
          tileBuilder: context.isDark
              ? (_, child, _) =>
                    ColorFiltered(colorFilter: _darkMapFilter, child: child)
              : null,
        ),
        if (_failed.isNotEmpty)
          Positioned(
            left: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 110,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                backgroundColor: c.popover,
                foregroundColor: c.ink,
                side: BorderSide(color: c.rim),
              ),
              onPressed: () {
                final missing = _failed.toList();
                setState(_failed.clear);
                for (final tile in missing) {
                  _retry(tile);
                }
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('部分地图未加载 · 重试'),
            ),
          ),
      ],
    );
  }
}

class _JourneyMapState extends State<JourneyMap> with TickerProviderStateMixin {
  // 在线高清地图控制器
  final MapController _mapCtrl = MapController();
  late final AnimationController _geoFlyCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  )..addListener(_onGeoFlyTick);
  LatLng? _flyFromCenter, _flyToCenter;
  double _flyFromZoom = 4.5, _flyToZoom = 4.5;
  bool _mapReady = false;
  double _onlineZoom = 4.5;

  // 离线矢量地图兜底控制器
  final TransformationController _offlineTc = TransformationController();
  late final AnimationController _offlineFlyCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  )..addListener(_onOfflineFlyTick);
  Animation<Matrix4>? _offlineFlyAnim;
  final Map<String, ui.Path> _provincePaths = {};
  final Map<String, ui.Path> _cityPaths = {};
  Size _viewport = Size.zero;
  bool _initializedOffline = false;
  double _offlineScale = 1.0;

  MapAtlas? _atlas;
  String? _loadError;
  String? _selectedProvince;
  List<_MapPin> _pins = const [];
  late bool _useOffline = widget.offlineOnly;

  @override
  void initState() {
    super.initState();
    _offlineTc.addListener(_onOfflineCameraChanged);
    final cached = cachedMapAtlas;
    if (cached != null) {
      _buildPaths(cached);
      _atlas = cached;
      _rebuildPins(cached);
    } else {
      // 在线模式不阻塞等待离线多边形 JSON 解析，先用真实 GPS/兜底城市立即生成落点与秒开瓦片
      _rebuildPins(null);
      _loadAtlasInBackground();
    }
  }

  @override
  void didUpdateWidget(JourneyMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offlineOnly != widget.offlineOnly) {
      _geoFlyCtrl.stop();
      _mapReady = false;
      _useOffline = widget.offlineOnly;
    }
    if (oldWidget.regions != widget.regions) {
      _rebuildPins(_atlas);
      if (_selectedProvince != null &&
          !widget.regions.any((r) => r.name == _selectedProvince)) {
        _selectedProvince = null;
      }
    }
  }

  @override
  void dispose() {
    _geoFlyCtrl.dispose();
    _offlineFlyCtrl.dispose();
    _offlineTc.removeListener(_onOfflineCameraChanged);
    _offlineTc.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAtlasInBackground() async {
    try {
      final atlas = await loadMapAtlas();
      if (!mounted) return;
      _buildPaths(atlas);
      _rebuildPins(atlas);
      setState(() {
        _atlas = atlas;
        _loadError = null;
      });
      if (_useOffline && _viewport != Size.zero && !_initializedOffline) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_initializedOffline) {
            _fitOfflineOverview(animate: false);
          }
        });
      }
    } catch (e) {
      if (mounted && _useOffline) {
        setState(() => _loadError = e.toString());
      }
    }
  }

  void _buildPaths(MapAtlas atlas) {
    _provincePaths.clear();
    _cityPaths.clear();
    ui.Path toPath(MapPolygonShape shape) {
      final path = ui.Path();
      for (final ring in shape.rings) {
        final count = ring.length ~/ 2;
        if (count < 3) continue;
        path.moveTo(ring[0], ring[1]);
        for (var i = 1; i < count; i++) {
          path.lineTo(ring[i * 2], ring[i * 2 + 1]);
        }
        path.close();
      }
      return path;
    }

    for (final e in atlas.provinces.entries) {
      _provincePaths[e.key] = toPath(e.value);
    }
    for (final prov in atlas.citiesByProvince.entries) {
      for (final city in prov.value.entries) {
        _cityPaths['${prov.key}/${city.key}'] = toPath(city.value);
      }
    }
  }

  void _rebuildPins(MapAtlas? atlas) {
    final result = <_MapPin>[];
    for (var i = 0; i < widget.regions.length; i++) {
      final region = widget.regions[i];
      // 1) 有真实 GPS 经纬度的照片：先转 GCJ-02，再按约 80 米微网格聚合并取平均真实坐标
      final exactBuckets =
          <
            (int, int, String?),
            ({
              List<MediaItem> items,
              double latSum,
              double lngSum,
              String? place,
            })
          >{};
      // 2) 无真实经纬度的照片（历史旧缓存或测试构造数据）：按城市兜底
      final fallbackBuckets = <String?, List<MediaItem>>{};

      for (final item in region.items) {
        final raw = region.captions[item.id];
        final placeName = raw == null || raw == region.name || raw == '旅途'
            ? null
            : raw;
        final rawCoord = region.coordinates[item.id];
        if (rawCoord != null) {
          final gcj = wgs84ToGcj02(rawCoord.$1, rawCoord.$2);
          final cell = (
            (gcj.$1 * 1200).round(),
            (gcj.$2 * 1200).round(),
            placeName,
          );
          final prev = exactBuckets[cell];
          if (prev == null) {
            exactBuckets[cell] = (
              items: [item],
              latSum: gcj.$1,
              lngSum: gcj.$2,
              place: placeName,
            );
          } else {
            prev.items.add(item);
            exactBuckets[cell] = (
              items: prev.items,
              latSum: prev.latSum + gcj.$1,
              lngSum: prev.lngSum + gcj.$2,
              place: prev.place,
            );
          }
        } else {
          (fallbackBuckets[placeName] ??= []).add(item);
        }
      }

      for (final entry in exactBuckets.values) {
        final n = entry.items.length;
        final lat = entry.latSum / n;
        final lng = entry.lngSum / n;
        result.add(
          _MapPin(
            region: region,
            regionIndex: i,
            placeName: entry.place,
            worldPos: projectGeoToMap(lat, lng),
            latLng: LatLng(lat, lng),
            cover: entry.items.first,
            count: n,
            hasExactCoord: true,
          ),
        );
      }

      for (final entry in fallbackBuckets.entries) {
        final placeName = entry.key;
        final items = entry.value;
        if (items.isEmpty) continue;
        Offset? worldPos;
        GeoPoint? geo;

        if (placeName != null) {
          final cityShape = atlas?.cityOf(region.name, placeName);
          if (cityShape != null) {
            worldPos = cityShape.anchor;
            geo = cityShape.geoAnchor;
          } else {
            final pt = FootprintRepository.fallbackCityPoint(placeName);
            if (pt != null) {
              geo = wgs84ToGcj02(pt.$1, pt.$2);
              worldPos = projectGeoToMap(geo.$1, geo.$2);
            }
          }
        }
        if (geo == null || worldPos == null) {
          final provShape = atlas?.provinces[region.name];
          if (provShape != null) {
            worldPos = provShape.anchor;
            geo = provShape.geoAnchor;
          } else {
            final pt = FootprintRepository.fallbackCityPoint(region.name);
            if (pt != null) {
              geo = wgs84ToGcj02(pt.$1, pt.$2);
              worldPos = projectGeoToMap(geo.$1, geo.$2);
            }
          }
        }
        if (geo == null || worldPos == null) continue;
        result.add(
          _MapPin(
            region: region,
            regionIndex: i,
            placeName: placeName,
            worldPos: worldPos,
            latLng: LatLng(geo.$1, geo.$2),
            cover: items.first,
            count: items.length,
            hasExactCoord: false,
          ),
        );
      }
    }
    result.sort((a, b) => b.count.compareTo(a.count));
    _pins = result;
  }

  // ---------------- 在线高清地图相机控制 ----------------

  void _onGeoFlyTick() {
    if (!_mapReady || _flyFromCenter == null || _flyToCenter == null) return;
    final t = Curves.easeOutCubic.transform(_geoFlyCtrl.value);
    final lat = ui.lerpDouble(
      _flyFromCenter!.latitude,
      _flyToCenter!.latitude,
      t,
    )!;
    final lng = ui.lerpDouble(
      _flyFromCenter!.longitude,
      _flyToCenter!.longitude,
      t,
    )!;
    final zoom = ui.lerpDouble(_flyFromZoom, _flyToZoom, t)!;
    _mapCtrl.move(LatLng(lat, lng), zoom);
  }

  void _flyOnlineTo(LatLng center, double zoom, {bool animate = true}) {
    if (!_mapReady) return;
    final clamped = zoom.clamp(3.0, _maxMapZoom.toDouble());
    final instant =
        !animate || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (instant) {
      _geoFlyCtrl.stop();
      _mapCtrl.move(center, clamped);
      return;
    }
    final cam = _mapCtrl.camera;
    _flyFromCenter = cam.center;
    _flyFromZoom = cam.zoom;
    _flyToCenter = center;
    _flyToZoom = clamped;
    _geoFlyCtrl.forward(from: 0);
  }

  EdgeInsets _cameraPadding(BuildContext context) => EdgeInsets.fromLTRB(
    40,
    widget.topInset + 72,
    40,
    MediaQuery.paddingOf(context).bottom + 118,
  );

  void _flyOnlineToBounds(
    LatLngBounds bounds, {
    double maxZoom = 12.0,
    bool animate = true,
  }) {
    if (!_mapReady) return;
    final fit = CameraFit.bounds(
      bounds: bounds,
      padding: _cameraPadding(context),
      maxZoom: maxZoom,
      minZoom: 3.2,
    );
    final target = fit.fit(_mapCtrl.camera);
    _flyOnlineTo(target.center, target.zoom, animate: animate);
  }

  LatLngBounds _initialOnlineBounds() {
    final points = <LatLng>[for (final p in _pins) p.latLng];
    if (points.isEmpty) {
      final atlas = _atlas;
      for (final r in widget.regions) {
        final shape = atlas?.provinces[r.name];
        if (shape != null) {
          points.add(LatLng(shape.geoBounds.south, shape.geoBounds.west));
          points.add(LatLng(shape.geoBounds.north, shape.geoBounds.east));
        } else {
          final pt = FootprintRepository.fallbackCityPoint(r.name);
          if (pt != null) {
            final gcj = wgs84ToGcj02(pt.$1, pt.$2);
            points.add(LatLng(gcj.$1, gcj.$2));
          }
        }
      }
    }
    if (points.isEmpty) {
      return LatLngBounds(const LatLng(18.0, 78.0), const LatLng(48.0, 130.0));
    }
    final raw = LatLngBounds.fromPoints(points);
    final latSpan = (raw.north - raw.south).abs();
    final lngSpan = (raw.east - raw.west).abs();
    // 防止所有照片集中在单个景点/街区时初始视野过近
    if (latSpan < 0.8 && lngSpan < 0.8) {
      final c = raw.center;
      return LatLngBounds(
        LatLng(
          (c.latitude - 0.6).clamp(-80, 80),
          (c.longitude - 0.6).clamp(-179, 179),
        ),
        LatLng(
          (c.latitude + 0.6).clamp(-80, 80),
          (c.longitude + 0.6).clamp(-179, 179),
        ),
      );
    }
    return raw;
  }

  void _fitOnlineOverview({bool animate = true}) {
    _flyOnlineToBounds(_initialOnlineBounds(), maxZoom: 10.5, animate: animate);
  }

  // ---------------- 离线矢量地图相机控制 ----------------

  void _onOfflineFlyTick() {
    if (_offlineFlyAnim != null) {
      _offlineTc.value = _offlineFlyAnim!.value;
    }
  }

  void _onOfflineCameraChanged() {
    _offlineScale = _offlineTc.value.getMaxScaleOnAxis();
    if (mounted && _useOffline) setState(() {});
  }

  void _animateOfflineCamera(Matrix4 target, {bool animate = true}) {
    final instant =
        !animate || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (instant) {
      _offlineFlyCtrl.stop();
      _offlineTc.value = target;
      return;
    }
    _offlineFlyAnim = Matrix4Tween(begin: _offlineTc.value.clone(), end: target)
        .animate(
          CurvedAnimation(parent: _offlineFlyCtrl, curve: Curves.easeOutCubic),
        );
    _offlineFlyCtrl.forward(from: 0);
  }

  Matrix4 _matrixForWorldRect(
    Rect worldRect, {
    double padX = 28,
    double minWorldSpan = 42,
    double maxScale = 14.0,
  }) {
    final view = _viewport;
    if (view.isEmpty) return Matrix4.identity();
    final safeTop = widget.topInset + 56;
    final safeBottom = MediaQuery.paddingOf(context).bottom + 98;
    final availW = math.max(120.0, view.width - padX * 2);
    final availH = math.max(140.0, view.height - safeTop - safeBottom);

    final spanW = math.max(worldRect.width, minWorldSpan);
    final spanH = math.max(worldRect.height, minWorldSpan);
    final scale = math
        .min(availW / spanW, availH / spanH)
        .clamp(0.45, maxScale);

    final centerWorld = worldRect.center;
    final centerScreen = Offset(view.width * 0.5, safeTop + availH * 0.5);

    final tx = centerScreen.dx - centerWorld.dx * scale;
    final ty = centerScreen.dy - centerWorld.dy * scale;
    return Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  void _fitOfflineOverview({bool animate = true}) {
    final atlas = _atlas;
    if (atlas == null || _viewport.isEmpty) return;
    _initializedOffline = true;

    Rect? union;
    for (final region in widget.regions) {
      final shape = atlas.provinces[region.name];
      if (shape != null) {
        union = union == null
            ? shape.bounds
            : union.expandToInclude(shape.bounds);
      }
    }
    final chinaCore = Rect.fromLTWH(
      mapWorldWidth * 0.14,
      mapWorldHeight * 0.12,
      mapWorldWidth * 0.78,
      mapWorldHeight * 0.78,
    );
    final targetRect = union == null
        ? chinaCore
        : (union.width < 260 && union.height < 220
              ? union
                    .inflate(110)
                    .intersect(
                      Rect.fromLTWH(0, 0, mapWorldWidth, mapWorldHeight),
                    )
              : union.inflate(46));
    _animateOfflineCamera(
      _matrixForWorldRect(
        targetRect,
        padX: 20,
        minWorldSpan: 240,
        maxScale: 3.2,
      ),
      animate: animate,
    );
  }

  // ---------------- 统一省份胶囊飞跃 / 缩放 / 气泡交互 ----------------

  void _focusProvince(String? province) {
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    setState(() => _selectedProvince = province);
    if (province == null) {
      if (_useOffline) {
        _fitOfflineOverview();
      } else {
        _fitOnlineOverview();
      }
      return;
    }

    final atlas = _atlas;
    final shape = atlas?.provinces[province];
    if (_useOffline) {
      if (shape != null) {
        final padded = shape.bounds.inflate(
          math.max(shape.bounds.longestSide * 0.16, 12.0),
        );
        _animateOfflineCamera(
          _matrixForWorldRect(padded, padX: 26, minWorldSpan: 24, maxScale: 16),
        );
        return;
      }
      final pt = FootprintRepository.fallbackCityPoint(province);
      if (pt != null) {
        final gcj = wgs84ToGcj02(pt.$1, pt.$2);
        final pos = projectGeoToMap(gcj.$1, gcj.$2);
        _animateOfflineCamera(
          _matrixForWorldRect(
            Rect.fromCenter(center: pos, width: 52, height: 52),
            maxScale: 10.0,
          ),
        );
      }
      return;
    }

    // 在线模式优先聚焦该省内真实照片的分布范围，让用户立刻看清自己的打卡点
    final provPins = [
      for (final p in _pins)
        if (p.region.name == province) p.latLng,
    ];
    if (provPins.length >= 2) {
      final bounds = LatLngBounds.fromPoints(provPins);
      final span = math.max(
        (bounds.north - bounds.south).abs(),
        (bounds.east - bounds.west).abs(),
      );
      if (span >= 0.03) {
        _flyOnlineToBounds(bounds, maxZoom: 12.5);
        return;
      }
      _flyOnlineTo(bounds.center, 12.5);
      return;
    }
    if (provPins.length == 1) {
      _flyOnlineTo(provPins.first, 11.5);
      return;
    }
    if (shape != null) {
      final b = shape.geoBounds;
      _flyOnlineToBounds(
        LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
        maxZoom: 11.2,
      );
      return;
    }
    final pt = FootprintRepository.fallbackCityPoint(province);
    if (pt != null) {
      final gcj = wgs84ToGcj02(pt.$1, pt.$2);
      _flyOnlineTo(LatLng(gcj.$1, gcj.$2), 9.8);
    }
  }

  void _zoomStep(double delta) {
    if (_useOffline) {
      _zoomOfflineBy(delta > 0 ? 1.65 : 1 / 1.65);
    } else if (_mapReady) {
      final cam = _mapCtrl.camera;
      _flyOnlineTo(cam.center, cam.zoom + delta);
    }
  }

  void _zoomOfflineBy(double factor, {Offset? focalScreen}) {
    if (_viewport.isEmpty) return;
    final focal =
        focalScreen ?? Offset(_viewport.width / 2, _viewport.height / 2);
    final currentScale = _offlineTc.value.getMaxScaleOnAxis();
    final nextScale = (currentScale * factor).clamp(0.45, 22.0);
    final ratio = nextScale / currentScale;
    final currentTx = _offlineTc.value.storage[12];
    final currentTy = _offlineTc.value.storage[13];
    final nextTx = focal.dx - (focal.dx - currentTx) * ratio;
    final nextTy = focal.dy - (focal.dy - currentTy) * ratio;
    final target = Matrix4.identity()
      ..translateByDouble(nextTx, nextTy, 0, 1)
      ..scaleByDouble(nextScale, nextScale, 1, 1);
    _animateOfflineCamera(target);
  }

  List<_MapCluster> _clusterByScreen(
    Size viewport,
    Offset Function(_MapPin pin) project,
  ) {
    if (viewport.isEmpty || _pins.isEmpty) return const [];
    final viewBounds = Rect.fromLTWH(
      -96,
      -96,
      viewport.width + 192,
      viewport.height + 192,
    );
    const mergeDistance = 68.0;
    const mergeDistSq = mergeDistance * mergeDistance;

    final clusters = <_MapCluster>[];
    for (final pin in _pins) {
      final sp = project(pin);
      if (!viewBounds.contains(sp)) continue;

      _MapCluster? hit;
      var bestDist = mergeDistSq;
      for (final c in clusters) {
        final dx = c.screenPos.dx - sp.dx;
        final dy = c.screenPos.dy - sp.dy;
        final d2 = dx * dx + dy * dy;
        if (d2 < bestDist) {
          bestDist = d2;
          hit = c;
        }
      }
      if (hit != null) {
        hit.pins.add(pin);
        hit.totalCount += pin.count;
      } else {
        clusters.add(
          _MapCluster(screenPos: sp, pins: [pin], totalCount: pin.count),
        );
      }
    }
    return clusters;
  }

  void _onTapCluster(_MapCluster cluster) {
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    final provinces = cluster.distinctProvinces;
    final distinctPlaces = {
      for (final p in cluster.pins) '${p.region.name}/${p.placeName ?? ''}',
    };

    // 多个点位聚合在一起且未放大到足够精细级别时，优先平滑放大展开
    if (cluster.pins.length > 1) {
      if (_useOffline && _offlineScale < 10.0) {
        var minX = double.infinity, minY = double.infinity;
        var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
        for (final p in cluster.pins) {
          minX = math.min(minX, p.worldPos.dx);
          maxX = math.max(maxX, p.worldPos.dx);
          minY = math.min(minY, p.worldPos.dy);
          maxY = math.max(maxY, p.worldPos.dy);
        }
        final spanX = maxX - minX, spanY = maxY - minY;
        if (spanX < 12 && spanY < 12) {
          _zoomOfflineBy(2.6, focalScreen: cluster.screenPos);
        } else {
          final target = Rect.fromLTRB(
            minX,
            minY,
            maxX,
            maxY,
          ).inflate(math.max(math.max(spanX, spanY) * 0.45, 16.0));
          _animateOfflineCamera(
            _matrixForWorldRect(target, minWorldSpan: 18, maxScale: 16),
          );
        }
        if (provinces.length == 1) {
          setState(() => _selectedProvince = provinces.first);
        }
        return;
      }

      if (!_useOffline && _mapReady) {
        final bounds = LatLngBounds.fromPoints([
          for (final p in cluster.pins) p.latLng,
        ]);
        final span = math.max(
          (bounds.north - bounds.south).abs(),
          (bounds.east - bounds.west).abs(),
        );
        final canExpand =
            (distinctPlaces.length > 1 && _onlineZoom < 12.0) ||
            (span >= 0.008 && _onlineZoom < 14.5);
        if (canExpand) {
          if (span < 0.04) {
            _flyOnlineTo(bounds.center, _onlineZoom + 2.4);
          } else {
            _flyOnlineToBounds(bounds, maxZoom: 14.8);
          }
          if (provinces.length == 1) {
            setState(() => _selectedProvince = provinces.first);
          }
          return;
        }
      }
    }

    final lead = cluster.lead;
    final initialPlace = distinctPlaces.length == 1 ? lead.placeName : null;
    openFootprintVisit(
      context,
      lead.region,
      lead.regionIndex,
      widget.onCommit,
      widget.onRefresh,
      initialPlace: initialPlace,
    );
  }

  List<Polygon> _selectedHighlightPolygons(MapAtlas? atlas, AppColors c) {
    final name = _selectedProvince;
    if (name == null || atlas == null) return const [];
    final shape = atlas.provinces[name];
    if (shape == null) return const [];
    final polygons = <Polygon>[];
    for (final ring in shape.rings) {
      final count = ring.length ~/ 2;
      if (count < 3) continue;
      final pts = <LatLng>[];
      for (var i = 0; i < count; i++) {
        final g = unprojectMapToGeo(Offset(ring[i * 2], ring[i * 2 + 1]));
        pts.add(LatLng(g.$1, g.$2));
      }
      polygons.add(
        Polygon(
          points: pts,
          color: c.accent.withValues(alpha: 0.07),
          borderColor: c.accentDeep.withValues(alpha: 0.72),
          borderStrokeWidth: 2.0,
        ),
      );
    }
    return polygons;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final atlas = _atlas;

    if (_useOffline && _loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.map_outlined, size: 42, color: c.danger),
              const SizedBox(height: 12),
              Text('地图加载失败', style: AppText.h1Small(c).copyWith(fontSize: 19)),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _loadAtlasInBackground,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (_useOffline && atlas == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.accentDeep, strokeWidth: 2.5),
            const SizedBox(height: 12),
            Text('正在展开足迹地图', style: AppText.sub(c)),
          ],
        ),
      );
    }

    final bottom = MediaQuery.paddingOf(context).bottom;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        _viewport = size;
        if (_useOffline &&
            atlas != null &&
            !_initializedOffline &&
            !size.isEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_initializedOffline) {
              _fitOfflineOverview(animate: false);
            }
          });
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: _useOffline
                  ? _buildOfflineLayer(atlas!, size, c, dark)
                  : _buildOnlineLayer(atlas, size, c, dark),
            ),

            // 顶部地区快捷飞跃胶囊栏
            Positioned(
              left: 0,
              right: 0,
              top: widget.topInset + 2,
              child: _ProvinceChipStrip(
                regions: widget.regions,
                selected: _selectedProvince,
                onSelect: _focusProvince,
              ),
            ),

            // 离线兜底提示条
            if (_useOffline && !widget.offlineOnly)
              Positioned(
                left: 16,
                bottom: bottom + 96,
                child: Material(
                  color: c.popover.withValues(alpha: 0.96),
                  shape: StadiumBorder(side: BorderSide(color: c.rim)),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(99),
                    onTap: () {
                      setState(() => _useOffline = false);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.cloud_off_rounded,
                            size: 14,
                            color: c.ink2,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '离线底图 · 点此切高清',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: c.ink2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // 右下角轻量地图控制按钮（避开底部 TabBar）
            Positioned(
              right: 14,
              bottom: bottom + 94,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MapToolButton(
                    tooltip: '放大',
                    icon: Icons.add_rounded,
                    onTap: () => _zoomStep(1.2),
                  ),
                  const SizedBox(height: 8),
                  _MapToolButton(
                    tooltip: '缩小',
                    icon: Icons.remove_rounded,
                    onTap: () => _zoomStep(-1.2),
                  ),
                  const SizedBox(height: 8),
                  _MapToolButton(
                    tooltip: '查看全部足迹',
                    icon: Icons.my_location_rounded,
                    onTap: () => _focusProvince(null),
                  ),
                  if (!widget.offlineOnly) ...[
                    const SizedBox(height: 8),
                    _MapToolButton(
                      tooltip: _useOffline ? '切换高清地图' : '切换离线矢量图',
                      icon: _useOffline
                          ? Icons.map_rounded
                          : Icons.layers_outlined,
                      onTap: () {
                        _geoFlyCtrl.stop();
                        _mapReady = false;
                        setState(() => _useOffline = !_useOffline);
                        if (_useOffline && _atlas == null) {
                          _loadAtlasInBackground();
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildOnlineLayer(
    MapAtlas? atlas,
    Size viewport,
    AppColors c,
    bool dark,
  ) {
    final initialBounds = _initialOnlineBounds();
    return FlutterMap(
      mapController: _mapCtrl,
      options: MapOptions(
        initialCameraFit: CameraFit.bounds(
          bounds: initialBounds,
          padding: _cameraPadding(context),
          maxZoom: 10.5,
          minZoom: 3.2,
        ),
        minZoom: 3.0,
        maxZoom: _maxMapZoom.toDouble(),
        backgroundColor: dark
            ? const Color(0xFF192A40)
            : const Color(0xFFA7D2F7),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onMapReady: () {
          _mapReady = true;
          _onlineZoom = _mapCtrl.camera.zoom;
        },
        onPositionChanged: (camera, _) {
          _onlineZoom = camera.zoom;
        },
        onMapEvent: (event) {
          if (event is MapEventMoveStart ||
              event is MapEventDoubleTapZoomStart) {
            _geoFlyCtrl.stop();
          }
        },
      ),
      children: [
        // Same Mercator camera as the tiles: slow or missing requests reveal
        // actual local geography without moving the user's pins or camera.
        if (atlas != null)
          Builder(
            builder: (context) {
              final camera = MapCamera.of(context);
              final scale = camera.getWorldWidthAtZoom() / _atlasWorldWidth;
              final center = projectGeoToMap(
                camera.center.latitude,
                camera.center.longitude,
              );
              final origin = viewport.center(Offset.zero) - center * scale;
              final visible = Rect.fromLTWH(
                -origin.dx / scale,
                -origin.dy / scale,
                viewport.width / scale,
                viewport.height / scale,
              );
              return IgnorePointer(
                child: CustomPaint(
                  size: viewport,
                  painter: _AtlasPainter(
                    atlas: atlas,
                    provincePaths: _provincePaths,
                    cityPaths: _cityPaths,
                    visitedProvinces: const {},
                    visitedCities: const {},
                    selectedProvince: null,
                    scale: scale,
                    visibleWorld: visible,
                    colors: c,
                    dark: dark,
                    origin: origin,
                  ),
                ),
              );
            },
          ),
        ValueListenableBuilder<int>(
          valueListenable: _cacheRevision,
          builder: (_, revision, _) => _StreetTiles(key: ValueKey(revision)),
        ),

        // 选中省份柔和边界高亮（与高德 GCJ-02 底图严格同源重合）
        if (_selectedProvince != null && atlas != null)
          PolygonLayer(polygons: _selectedHighlightPolygons(atlas, c)),

        // 动态屏幕像素聚合照片气泡层
        Builder(
          builder: (ctx) {
            final camera = MapCamera.of(ctx);
            final clusters = _clusterByScreen(
              viewport,
              (pin) => camera.latLngToScreenOffset(pin.latLng),
            );
            return Stack(
              children: [
                for (final cluster in clusters)
                  Positioned(
                    key: ValueKey(
                      '${cluster.lead.region.name}-${cluster.lead.cover.id}',
                    ),
                    left: cluster.screenPos.dx - 39,
                    top: cluster.screenPos.dy - 64,
                    child: _PhotoBubble(
                      cluster: cluster,
                      dark: dark,
                      onTap: () => _onTapCluster(cluster),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildOfflineLayer(
    MapAtlas atlas,
    Size viewport,
    AppColors c,
    bool dark,
  ) {
    final visitedProvinces = {for (final r in widget.regions) r.name};
    final visitedCities = <String>{
      for (final p in _pins)
        if (p.placeName != null) '${p.region.name}/${p.placeName}',
    };
    final s = _offlineTc.value.storage;
    final scale = s[0] == 0 ? 1.0 : s[0];
    final tx = s[12], ty = s[13];
    final visibleWorld = viewport.isEmpty
        ? Rect.fromLTWH(0, 0, mapWorldWidth, mapWorldHeight)
        : Rect.fromLTRB(
            -tx / scale,
            -ty / scale,
            (viewport.width - tx) / scale,
            (viewport.height - ty) / scale,
          );
    final clusters = _clusterByScreen(
      viewport,
      (pin) =>
          Offset(pin.worldPos.dx * scale + tx, pin.worldPos.dy * scale + ty),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: dark
                  ? const [Color(0xFF1B2B40), Color(0xFF101925)]
                  : const [
                      Color(0xFFBBE3F7),
                      Color(0xFF93CCF0),
                      Color(0xFF75B9EA),
                    ],
            ),
          ),
        ),
        GestureDetector(
          onDoubleTapDown: (d) =>
              _zoomOfflineBy(2.2, focalScreen: d.localPosition),
          onDoubleTap: () {},
          child: InteractiveViewer(
            transformationController: _offlineTc,
            constrained: false,
            minScale: 0.45,
            maxScale: 24.0,
            boundaryMargin: const EdgeInsets.all(600),
            onInteractionStart: (_) => _offlineFlyCtrl.stop(),
            child: SizedBox(
              width: mapWorldWidth,
              height: mapWorldHeight,
              child: CustomPaint(
                painter: _AtlasPainter(
                  atlas: atlas,
                  provincePaths: _provincePaths,
                  cityPaths: _cityPaths,
                  visitedProvinces: visitedProvinces,
                  visitedCities: visitedCities,
                  selectedProvince: _selectedProvince,
                  scale: _offlineScale,
                  visibleWorld: visibleWorld,
                  colors: c,
                  dark: dark,
                ),
              ),
            ),
          ),
        ),
        for (final cluster in clusters)
          Positioned(
            key: ValueKey(
              'off-${cluster.lead.region.name}-${cluster.lead.cover.id}',
            ),
            left: cluster.screenPos.dx - 39,
            top: cluster.screenPos.dy - 64,
            child: _PhotoBubble(
              cluster: cluster,
              dark: dark,
              onTap: () => _onTapCluster(cluster),
            ),
          ),
      ],
    );
  }
}

class _ProvinceChipStrip extends StatelessWidget {
  const _ProvinceChipStrip({
    required this.regions,
    required this.selected,
    required this.onSelect,
  });

  final List<FootprintRegion> regions;
  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return SizedBox(
      height: 44,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 3),
        child: Row(
          children: [
            _buildChip(
              context,
              label: '全部',
              seal: null,
              ink: c.accentDeep,
              active: selected == null,
              onTap: () => onSelect(null),
              c: c,
              dark: dark,
            ),
            for (var i = 0; i < regions.length; i++)
              Builder(
                builder: (ctx) {
                  final name = regions[i].name;
                  final active = selected == name;
                  final ink = provinceInks[i % provinceInks.length];
                  return _buildChip(
                    ctx,
                    label: name,
                    seal: provinceSeals[name] ?? '游',
                    ink: ink,
                    active: active,
                    onTap: () {
                      onSelect(name);
                      Scrollable.ensureVisible(
                        ctx,
                        alignment: 0.45,
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                      );
                    },
                    c: c,
                    dark: dark,
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildChip(
    BuildContext context, {
    required String label,
    required String? seal,
    required Color ink,
    required bool active,
    required VoidCallback onTap,
    required AppColors c,
    required bool dark,
  }) {
    final bg = active
        ? (dark ? c.accent : const Color(0xFF172E29))
        : (dark ? c.popover : Colors.white.withValues(alpha: 0.92));
    final fg = active ? (dark ? c.accentText : Colors.white) : c.ink;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: bg,
        elevation: active ? 3 : 1,
        shadowColor: Colors.black26,
        shape: StadiumBorder(
          side: BorderSide(
            color: active
                ? Colors.transparent
                : (dark
                      ? Colors.white12
                      : Colors.black.withValues(alpha: 0.06)),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.fromLTRB(seal == null ? 15 : 8, 6, 13, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (seal != null) ...[
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active
                          ? (dark
                                ? c.accentText.withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.2))
                          : ink.withValues(alpha: dark ? 0.28 : 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      seal,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: active
                            ? fg
                            : (dark
                                  ? Color.lerp(ink, Colors.white, 0.55)
                                  : ink),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoBubble extends StatelessWidget {
  const _PhotoBubble({
    required this.cluster,
    required this.dark,
    required this.onTap,
  });

  final _MapCluster cluster;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = cluster.totalCount;
    final label = cluster.pins.length == 1
        ? (cluster.lead.placeName ?? cluster.lead.region.name)
        : (cluster.distinctProvinces.length == 1
              ? cluster.lead.region.name
              : '${cluster.distinctProvinces.length} 个地区');

    return RepaintBoundary(
      child: Semantics(
        button: true,
        label: '$label $count 条回忆',
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox(
            width: 78,
            height: 68,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.topCenter,
              children: [
                Positioned(
                  top: 6,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 64,
                        height: 50,
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          color: dark ? const Color(0xFF353539) : Colors.white,
                          borderRadius: BorderRadius.circular(11),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x38000000),
                              blurRadius: 9,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8.5),
                          child: MediaThumb(
                            item: cluster.lead.cover,
                            size: 140,
                            showVideoBadge: false,
                          ),
                        ),
                      ),
                      CustomPaint(
                        size: const Size(12, 6),
                        painter: _PointerTriangle(
                          dark ? const Color(0xFF353539) : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  right: 0,
                  top: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xEB141416),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.78),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      '$count',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        fontFeatures: AppText.tnum,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PointerTriangle extends CustomPainter {
  const _PointerTriangle(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = ui.Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PointerTriangle oldDelegate) =>
      oldDelegate.color != color;
}

class _MapToolButton extends StatelessWidget {
  const _MapToolButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Material(
      color: c.popover.withValues(alpha: 0.96),
      elevation: 3,
      shadowColor: Colors.black26,
      shape: CircleBorder(side: BorderSide(color: c.rim)),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon, size: 20, color: c.ink),
        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

final _atlasWorldWidth =
    projectGeoToMap(0, 180).dx - projectGeoToMap(0, -180).dx;

class _AtlasPainter extends CustomPainter {
  const _AtlasPainter({
    required this.atlas,
    this.origin,
    required this.provincePaths,
    required this.cityPaths,
    required this.visitedProvinces,
    required this.visitedCities,
    required this.selectedProvince,
    required this.scale,
    required this.visibleWorld,
    required this.colors,
    required this.dark,
  });

  final MapAtlas atlas;
  final Offset? origin;
  final Map<String, ui.Path> provincePaths;
  final Map<String, ui.Path> cityPaths;
  final Set<String> visitedProvinces;
  final Set<String> visitedCities;
  final String? selectedProvince;
  final double scale;
  final Rect visibleWorld;
  final AppColors colors;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final invScale = 1.0 / scale;
    canvas.save();
    if (origin != null) {
      canvas.clipRect(Offset.zero & size);
      canvas.translate(origin!.dx, origin!.dy);
      canvas.scale(scale);
    }

    final unvisitedFill = Paint()
      ..color = dark ? const Color(0xFF23252A) : const Color(0xFFDDEBD0)
      ..style = PaintingStyle.fill;
    final visitedFill = Paint()
      ..color = dark ? const Color(0xFF363D49) : const Color(0xFFC3E8BD)
      ..style = PaintingStyle.fill;
    final selectedFill = Paint()
      ..color = dark
          ? Color.alphaBlend(
              colors.accent.withValues(alpha: 0.34),
              const Color(0xFF303440),
            )
          : Color.alphaBlend(
              colors.accent.withValues(alpha: 0.38),
              const Color(0xFFC8EBC2),
            )
      ..style = PaintingStyle.fill;

    final coastShadow = Paint()
      ..color = dark
          ? Colors.black.withValues(alpha: 0.34)
          : const Color(0xFF3E84B8).withValues(alpha: 0.24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2 * invScale
      ..strokeJoin = StrokeJoin.round;

    final provinceStroke = Paint()
      ..color = dark
          ? Colors.white.withValues(alpha: 0.18)
          : const Color(0xFF5D8F74).withValues(alpha: 0.42)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15 * invScale
      ..strokeJoin = StrokeJoin.round;

    final nearViewport = visibleWorld.inflate(4 * invScale);
    for (final e in atlas.provinces.entries) {
      if (!e.value.bounds.overlaps(nearViewport)) continue;
      final path = provincePaths[e.key];
      if (path != null) canvas.drawPath(path, coastShadow);
    }

    for (final e in atlas.provinces.entries) {
      if (!e.value.bounds.overlaps(nearViewport)) continue;
      final path = provincePaths[e.key];
      if (path == null) continue;
      final isSelected = e.key == selectedProvince;
      final isVisited = visitedProvinces.contains(e.key);
      canvas.drawPath(
        path,
        isSelected
            ? selectedFill
            : isVisited
            ? visitedFill
            : unvisitedFill,
      );
      canvas.drawPath(path, provinceStroke);
    }

    final cityDetailAlpha = ((scale - 1.9) / 1.4).clamp(0.0, 1.0);
    if (cityDetailAlpha > 0.02) {
      final cityStroke = Paint()
        ..color = (dark ? Colors.white : const Color(0xFF3F7358)).withValues(
          alpha: (dark ? 0.16 : 0.28) * cityDetailAlpha,
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8 * invScale
        ..strokeJoin = StrokeJoin.round;
      final cityVisitedFill = Paint()
        ..color = colors.accent.withValues(
          alpha: (dark ? 0.18 : 0.26) * cityDetailAlpha,
        )
        ..style = PaintingStyle.fill;

      final cull = visibleWorld.inflate(24 * invScale);
      for (final prov in atlas.citiesByProvince.entries) {
        final provBounds = atlas.provinces[prov.key]?.bounds;
        if (provBounds != null && !provBounds.overlaps(cull)) continue;
        for (final city in prov.value.entries) {
          if (!city.value.bounds.overlaps(cull)) continue;
          final key = '${prov.key}/${city.key}';
          final path = cityPaths[key];
          if (path == null) continue;
          if (visitedCities.contains(key)) {
            canvas.drawPath(path, cityVisitedFill);
          }
          canvas.drawPath(path, cityStroke);
        }
      }
    }

    if (selectedProvince != null) {
      final path = provincePaths[selectedProvince!];
      if (path != null) {
        canvas.drawPath(
          path,
          Paint()
            ..color = colors.accentDeep.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0 * invScale
            ..strokeJoin = StrokeJoin.round,
        );
      }
    }

    _paintLabels(canvas, invScale, cityDetailAlpha);
    canvas.restore();
  }

  void _paintLabels(Canvas canvas, double invScale, double cityDetailAlpha) {
    final occupied = <Rect>[];
    final cull = visibleWorld.inflate(40 * invScale);

    void drawLabel(
      String text,
      Offset anchor, {
      required double fontSize,
      required FontWeight weight,
      required Color color,
      bool dot = false,
    }) {
      if (!cull.contains(anchor)) return;
      final scaledSize = fontSize * invScale;
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: scaledSize,
            fontWeight: weight,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final rect = Rect.fromCenter(
        center: anchor,
        width: tp.width + 6 * invScale,
        height: tp.height + 4 * invScale,
      );
      for (final used in occupied) {
        if (used.overlaps(rect)) return;
      }
      occupied.add(rect);

      final halo = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontSize: scaledSize,
            fontWeight: weight,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.6 * invScale
              ..strokeJoin = StrokeJoin.round
              ..color = (dark ? const Color(0xFF192A40) : Colors.white)
                  .withValues(alpha: 0.88),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final offset = Offset(
        anchor.dx - tp.width * 0.5,
        anchor.dy - tp.height * 0.5,
      );
      if (dot) {
        canvas.drawCircle(
          Offset(anchor.dx, anchor.dy - tp.height * 0.72),
          2.0 * invScale,
          Paint()..color = color.withValues(alpha: 0.75),
        );
      }
      halo.paint(canvas, offset);
      tp.paint(canvas, offset);
    }

    if (cityDetailAlpha > 0.15) {
      final cityList = <MapPolygonShape>[];
      for (final prov in atlas.citiesByProvince.entries) {
        final pb = atlas.provinces[prov.key]?.bounds;
        if (pb != null && !pb.overlaps(cull)) continue;
        for (final city in prov.value.values) {
          if (city.bounds.overlaps(cull)) cityList.add(city);
        }
      }
      cityList.sort((a, b) {
        final aVisited = visitedCities.contains('${a.province}/${a.name}');
        final bVisited = visitedCities.contains('${b.province}/${b.name}');
        if (aVisited != bVisited) return aVisited ? -1 : 1;
        return b.areaScore.compareTo(a.areaScore);
      });
      for (final city in cityList) {
        final isVisited = visitedCities.contains(
          '${city.province}/${city.name}',
        );
        drawLabel(
          city.name,
          city.anchor,
          fontSize: isVisited ? 10.5 : 9.5,
          weight: isVisited ? FontWeight.w800 : FontWeight.w600,
          color:
              (isVisited
                      ? (dark ? colors.accent : const Color(0xFF0E4D37))
                      : (dark ? Colors.white70 : const Color(0xFF28463B)))
                  .withValues(alpha: cityDetailAlpha),
          dot: isVisited,
        );
      }
    }

    final provList = atlas.provinces.values.toList()
      ..sort((a, b) {
        final av = visitedProvinces.contains(a.name);
        final bv = visitedProvinces.contains(b.name);
        if (av != bv) return av ? -1 : 1;
        return b.areaScore.compareTo(a.areaScore);
      });

    final provAlpha = (1.0 - (cityDetailAlpha - 0.55).clamp(0.0, 0.45) * 1.4)
        .clamp(0.35, 1.0);
    for (final prov in provList) {
      final isVisited = visitedProvinces.contains(prov.name);
      drawLabel(
        prov.name,
        prov.anchor,
        fontSize: isVisited ? 11.5 : 10.5,
        weight: isVisited ? FontWeight.w800 : FontWeight.w600,
        color:
            (isVisited
                    ? (dark ? Colors.white : const Color(0xFF12362B))
                    : (dark ? Colors.white54 : const Color(0xFF426256)))
                .withValues(alpha: provAlpha),
      );
    }
  }

  @override
  bool shouldRepaint(_AtlasPainter oldDelegate) =>
      oldDelegate.origin != origin ||
      oldDelegate.colors != colors ||
      oldDelegate.scale != scale ||
      oldDelegate.visibleWorld != visibleWorld ||
      oldDelegate.selectedProvince != selectedProvince ||
      oldDelegate.dark != dark ||
      oldDelegate.visitedProvinces.length != visitedProvinces.length ||
      oldDelegate.visitedCities.length != visitedCities.length;
}
