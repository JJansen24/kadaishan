import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import 'journey_timeline.dart';

part 'trip_route_map.dart';
part 'photo_location.dart';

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
      await current
          .destroy(deleteCache: true)
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // 忽略测试环境、超时或缓存未初始化时的异常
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
/// 国内 40ms 秒开的高德高清矢量底图（100% GCJ-02）+ 28MB 持久化磁盘缓存，
/// 与经 `wgs84ToGcj02` 纠偏后的照片真实 GPS 点位及省界轮廓严丝合缝对齐；
/// 瓦片尚未加载或断网时自动以极轻量本地陆地轮廓垫底防白屏。
class JourneyMap extends StatefulWidget {
  const JourneyMap({
    super.key,
    required this.regions,
    required this.onRefresh,
    required this.topInset,
    this.onCommit,
  });

  final List<FootprintRegion> regions;
  final Future<void> Function() onRefresh;
  final Future<int> Function(List<String>)? onCommit;
  final double topInset;

  @override
  State<JourneyMap> createState() => _JourneyMapState();
}

class _MapPin {
  const _MapPin({
    required this.region,
    required this.regionIndex,
    required this.placeName,
    required this.latLng,
    required this.cover,
    required this.items,
    required this.count,
    required this.hasExactCoord,
  });

  final FootprintRegion region;
  final int regionIndex;
  final String? placeName;
  final LatLng latLng;
  final MediaItem cover;
  final List<MediaItem> items;
  final int count;
  final bool hasExactCoord;
}

class _MapCluster {
  _MapCluster({
    required this.screenPos,
    required this.anchorLatLng,
    required this.pins,
    required this.totalCount,
  });

  final Offset screenPos;
  final LatLng anchorLatLng;
  final List<_MapPin> pins;
  int totalCount;

  _MapPin get lead => pins.first;

  Set<String> get distinctProvinces => {for (final p in pins) p.region.name};

  /// 收集此气泡内所包含的全部精确照片（按拍摄时间倒序去重）。
  List<MediaItem> collectItems() {
    if (pins.length == 1) return pins.first.items;
    final seen = <String>{};
    final all = <MediaItem>[];
    for (final p in pins) {
      for (final item in p.items) {
        if (seen.add(item.id)) all.add(item);
      }
    }
    all.sort((a, b) {
      final t = b.createdAt.compareTo(a.createdAt);
      return t == 0 ? a.id.compareTo(b.id) : t;
    });
    return all;
  }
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
  const _StreetTiles({super.key, required this.flying});

  /// 程序大跨度飞行动画期间暂缓中间过渡 zoom 层的废瓦片解码，落定后一次性精准补齐。
  final ValueListenable<bool> flying;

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

  Timer? _throttleTimer;
  TileUpdateEvent? _recentEvent;
  TileUpdateEvent? _deferredAfterFlight;
  EventSink<TileUpdateEvent>? _activeSink;
  bool _trailingCall = false;

  late final TileUpdateTransformer _updates = StreamTransformer.fromHandlers(
    handleData: _handleTileUpdate,
    handleDone: (sink) {
      _throttleTimer?.cancel();
      _throttleTimer = null;
      _activeSink = null;
      sink.close();
    },
  );

  @override
  void initState() {
    super.initState();
    widget.flying.addListener(_onFlyingChanged);
  }

  @override
  void didUpdateWidget(_StreetTiles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flying != widget.flying) {
      oldWidget.flying.removeListener(_onFlyingChanged);
      widget.flying.addListener(_onFlyingChanged);
    }
  }

  void _onFlyingChanged() {
    if (widget.flying.value) return;
    final pending = _deferredAfterFlight;
    final sink = _activeSink;
    _deferredAfterFlight = null;
    if (pending != null && sink != null) {
      _throttleTimer?.cancel();
      _throttleTimer = null;
      _trailingCall = false;
      sink.add(pending);
    }
  }

  void _handleTileUpdate(
    TileUpdateEvent event,
    EventSink<TileUpdateEvent> sink,
  ) {
    if (event.wasTriggeredByTap()) return;
    _activeSink = sink;
    if (widget.flying.value) {
      // 飞行途中仅记录最新相机位置，跳过中间废 zoom 层瓦片读取与 PNG 解码
      _deferredAfterFlight = event;
      return;
    }
    _deferredAfterFlight = null;
    _recentEvent = event;
    if (_throttleTimer == null) {
      sink.add(event);
      _throttleTimer = Timer(const Duration(milliseconds: 85), () {
        _throttleTimer = null;
        if (_trailingCall && _recentEvent != null && !widget.flying.value) {
          _trailingCall = false;
          _handleTileUpdate(_recentEvent!, sink);
        }
      });
    } else {
      _trailingCall = true;
    }
  }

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
    widget.flying.removeListener(_onFlyingChanged);
    _throttleTimer?.cancel();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    Widget tileLayer = TileLayer(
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
    );
    if (context.isDark) {
      // 整层共用一次 ColorFiltered，避免每张瓦片各自开辟离屏 saveLayer（每帧 20~30 次 -> 1 次）
      tileLayer = ColorFiltered(colorFilter: _darkMapFilter, child: tileLayer);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        tileLayer,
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

class _JourneyMapState extends State<JourneyMap>
    with SingleTickerProviderStateMixin {
  final MapController _mapCtrl = MapController();
  late final AnimationController _geoFlyCtrl =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 440),
        )
        ..addListener(_onGeoFlyTick)
        ..addStatusListener(_onGeoFlyStatus);
  final ValueNotifier<bool> _flying = ValueNotifier<bool>(false);
  LatLng? _flyFromCenter, _flyToCenter;
  double _flyFromZoom = 4.5, _flyToZoom = 4.5;
  bool _mapReady = false;
  double _onlineZoom = 4.5;
  List<_MapCluster> _lastOnlineClusters = const [];
  LatLngBounds? _cachedInitialBounds;

  // 选中省份高亮多边形缓存（避免每帧反复反投影上千个海岛与海岸线顶点）
  String? _cachedPolyProvince;
  MapAtlas? _cachedPolyAtlas;
  Color? _cachedPolyAccent;
  List<Polygon> _cachedHighlightPolys = const [];

  ui.Path? _underlayLandPath;
  MapAtlas? _atlas;
  String? _selectedProvince;
  List<_MapPin> _pins = const [];

  @override
  void initState() {
    super.initState();
    final cached = cachedMapAtlas;
    if (cached != null) {
      _buildUnderlayPath(cached);
      _atlas = cached;
      _rebuildPins(cached);
    } else {
      // 不阻塞等待离线多边形 JSON 解析，先用真实 GPS/兜底城市立即生成落点与秒开瓦片
      _rebuildPins(null);
      _loadAtlasInBackground();
    }
  }

  @override
  void didUpdateWidget(JourneyMap oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    _flying.dispose();
    _mapCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAtlasInBackground() async {
    try {
      final atlas = await loadMapAtlas();
      if (!mounted) return;
      _buildUnderlayPath(atlas);
      _rebuildPins(atlas);
      setState(() => _atlas = atlas);
    } catch (_) {
      // 垫底矢量轮廓加载失败不影响高清瓦片主流程
    }
  }

  void _buildUnderlayPath(MapAtlas atlas) {
    final underlayPath = ui.Path();
    // 为高清瓦片背后预建极轻量抽稀陆地路径（总顶点由 23,703 压至 ~1,400，单次 drawPath <0.05ms）
    for (final shape in atlas.provinces.values) {
      for (final ring in shape.rings) {
        final count = ring.length ~/ 2;
        if (count < 4) continue;
        var minX = ring[0], maxX = ring[0], minY = ring[1], maxY = ring[1];
        for (var i = 1; i < count; i++) {
          final x = ring[i * 2], y = ring[i * 2 + 1];
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
        if ((maxX - minX) * (maxY - minY) < 0.8) continue;
        final step = count > 48 ? (count / 48).ceil() : 1;
        underlayPath.moveTo(ring[0], ring[1]);
        for (var i = step; i < count; i += step) {
          underlayPath.lineTo(ring[i * 2], ring[i * 2 + 1]);
        }
        underlayPath.close();
      }
    }
    _underlayLandPath = underlayPath;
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
            latLng: LatLng(lat, lng),
            cover: entry.items.first,
            items: List<MediaItem>.unmodifiable(entry.items),
            count: n,
            hasExactCoord: true,
          ),
        );
      }

      for (final entry in fallbackBuckets.entries) {
        final placeName = entry.key;
        final items = entry.value;
        if (items.isEmpty) continue;
        GeoPoint? geo;

        if (placeName != null) {
          final cityShape = atlas?.cityOf(region.name, placeName);
          if (cityShape != null) {
            geo = cityShape.geoAnchor;
          } else {
            final pt = FootprintRepository.fallbackCityPoint(placeName);
            if (pt != null) geo = wgs84ToGcj02(pt.$1, pt.$2);
          }
        }
        if (geo == null) {
          final provShape = atlas?.provinces[region.name];
          if (provShape != null) {
            geo = provShape.geoAnchor;
          } else {
            final pt = FootprintRepository.fallbackCityPoint(region.name);
            if (pt != null) geo = wgs84ToGcj02(pt.$1, pt.$2);
          }
        }
        if (geo == null) continue;
        result.add(
          _MapPin(
            region: region,
            regionIndex: i,
            placeName: placeName,
            latLng: LatLng(geo.$1, geo.$2),
            cover: items.first,
            items: List<MediaItem>.unmodifiable(items),
            count: items.length,
            hasExactCoord: false,
          ),
        );
      }
    }
    result.sort((a, b) => b.count.compareTo(a.count));
    _pins = result;
    _cachedInitialBounds = null;
  }

  // ---------------- 在线高清地图相机控制 ----------------

  void _stopGeoFly() {
    _geoFlyCtrl.stop();
    if (_flying.value) {
      _flying.value = false;
      if (mounted) setState(() {});
    }
  }

  void _onGeoFlyStatus(AnimationStatus status) {
    // 仅在动画正常播完时解冻；不能监听 dismissed，因为 forward(from: 0)
    // 会先同步派发一次 dismissed，导致连续飞行时 _flying 在第 0ms 被误重置。
    if (status == AnimationStatus.completed) {
      if (_flying.value) {
        _flying.value = false;
        if (mounted) setState(() {});
      }
    }
  }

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
      _stopGeoFly();
      _mapCtrl.move(center, clamped);
      return;
    }
    final cam = _mapCtrl.camera;
    _flyFromCenter = cam.center;
    _flyFromZoom = cam.zoom;
    _flyToCenter = center;
    _flyToZoom = clamped;
    // 大跨度飞行时标记 _flying=true：暂缓中间层瓦片解码、省界重剖分与气泡裂变，满帧直达目标
    final largeJump =
        (clamped - cam.zoom).abs() >= 1.2 ||
        (center.latitude - cam.center.latitude).abs() >= 1.5 ||
        (center.longitude - cam.center.longitude).abs() >= 1.5;
    if (_flying.value != largeJump) {
      _flying.value = largeJump;
    }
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
    final cached = _cachedInitialBounds;
    if (cached != null) return cached;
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
      return _cachedInitialBounds = LatLngBounds(
        const LatLng(18.0, 78.0),
        const LatLng(48.0, 130.0),
      );
    }
    final raw = LatLngBounds.fromPoints(points);
    final latSpan = (raw.north - raw.south).abs();
    final lngSpan = (raw.east - raw.west).abs();
    // 防止所有照片集中在单个景点/街区时初始视野过近
    if (latSpan < 0.8 && lngSpan < 0.8) {
      final c = raw.center;
      return _cachedInitialBounds = LatLngBounds(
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
    return _cachedInitialBounds = raw;
  }

  void _fitOnlineOverview({bool animate = true}) {
    _flyOnlineToBounds(_initialOnlineBounds(), maxZoom: 10.5, animate: animate);
  }

  // ---------------- 省份胶囊飞跃 / 缩放 / 气泡交互 ----------------

  void _focusProvince(String? province) {
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    setState(() => _selectedProvince = province);
    if (province == null) {
      _fitOnlineOverview();
      return;
    }

    // 优先聚焦该省内真实照片的分布范围，让用户立刻看清自己的打卡点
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
    final shape = _atlas?.provinces[province];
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
    if (!_mapReady) return;
    final cam = _mapCtrl.camera;
    _flyOnlineTo(cam.center, cam.zoom + delta);
  }

  /// O(N) 屏幕空间网格哈希聚合（替代 O(N×K) 暴力双循环，数千张照片也能在 0.1ms 内完成聚合）。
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
    const cellSize = 68.0;
    const mergeDistSq = cellSize * cellSize;

    final grid = <int, List<_MapCluster>>{};
    final clusters = <_MapCluster>[];

    int cellKey(int gx, int gy) => ((gx + 2048) << 16) | ((gy + 2048) & 0xFFFF);

    for (final pin in _pins) {
      final sp = project(pin);
      if (!viewBounds.contains(sp)) continue;

      final gx = (sp.dx / cellSize).floor();
      final gy = (sp.dy / cellSize).floor();

      _MapCluster? hit;
      var bestDist = mergeDistSq;
      for (var dxCell = -1; dxCell <= 1; dxCell++) {
        for (var dyCell = -1; dyCell <= 1; dyCell++) {
          final bucket = grid[cellKey(gx + dxCell, gy + dyCell)];
          if (bucket == null) continue;
          for (final c in bucket) {
            final dx = c.screenPos.dx - sp.dx;
            final dy = c.screenPos.dy - sp.dy;
            final d2 = dx * dx + dy * dy;
            if (d2 < bestDist) {
              bestDist = d2;
              hit = c;
            }
          }
        }
      }

      if (hit != null) {
        hit.pins.add(pin);
        hit.totalCount += pin.count;
      } else {
        final created = _MapCluster(
          screenPos: sp,
          anchorLatLng: pin.latLng,
          pins: [pin],
          totalCount: pin.count,
        );
        clusters.add(created);
        (grid[cellKey(gx, gy)] ??= []).add(created);
      }
    }
    return clusters;
  }

  /// 飞行期间冻结裂变：仅按当前相机平移已有气泡（0 新建 Widget、0 并发原生解码）。
  List<_MapCluster> _reprojectFrozenClusters(
    Size viewport,
    Offset Function(LatLng pos) projectLatLng,
  ) {
    final viewBounds = Rect.fromLTWH(
      -96,
      -96,
      viewport.width + 192,
      viewport.height + 192,
    );
    final result = <_MapCluster>[];
    for (final c in _lastOnlineClusters) {
      final sp = projectLatLng(c.anchorLatLng);
      if (!viewBounds.contains(sp)) continue;
      result.add(
        _MapCluster(
          screenPos: sp,
          anchorLatLng: c.anchorLatLng,
          pins: c.pins,
          totalCount: c.totalCount,
        ),
      );
    }
    return result;
  }

  Future<void> _onTapCluster(_MapCluster cluster) async {
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    final provinces = cluster.distinctProvinces;
    final distinctPlaces = {
      for (final p in cluster.pins) '${p.region.name}/${p.placeName ?? ''}',
    };

    // 多个点位聚合在一起且未放大到足够精细级别时，优先平滑放大展开
    if (cluster.pins.length > 1 && _mapReady) {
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

    final lead = cluster.lead;
    final region = lead.region;
    final initialPlace = distinctPlaces.length == 1 ? lead.placeName : null;
    final clusterItems = cluster.collectItems();

    // 若当前气泡只是该城市或省份的局部子集（例如深圳共 10 张，但宝安气泡仅含 2 张），
    // 默认精确聚焦展示这 2 张，同时在顶部保留切回全城/全省的入口。
    final int scopeTotal;
    if (initialPlace != null) {
      scopeTotal = region.items
          .where((m) => region.captions[m.id] == initialPlace)
          .length;
    } else {
      scopeTotal = region.items.length;
    }
    final isSubset =
        clusterItems.isNotEmpty && clusterItems.length < scopeTotal;

    final previous = _mapCtrl.camera;
    void focus(double extent, {bool animate = false}) {
      if (!mounted || !_mapReady) return;
      final cam = _mapCtrl.camera;
      final size = cam.nonRotatedSize;
      // 气泡尖端位于锚点，给顶部筛选栏和气泡本身预留空间。
      final top = widget.topInset + 95;
      final targetY = math.max(top, (top + size.height * (1 - extent)) * .5);
      final delta = Offset(0, size.height * .5 - targetY);
      final projected = cam.latLngToScreenOffset(cluster.anchorLatLng);
      _flyOnlineTo(
        cam.screenOffsetToLatLng(projected + delta),
        cam.zoom,
        animate: animate,
      );
    }

    focus(.55, animate: true);
    await openFootprintVisit(
      context,
      region,
      lead.regionIndex,
      widget.onCommit,
      widget.onRefresh,
      onExtent: (t) => focus(t),
      initialPlace: initialPlace,
      focusItems: isSubset ? clusterItems : null,
      focusLabel: isSubset ? (initialPlace ?? region.name) : null,
    );
    if (mounted && _mapReady) _flyOnlineTo(previous.center, previous.zoom);
  }

  /// 缓存并轻度抽稀选中省份的边界多边形：过滤微小离岸礁石环、限制长环顶点数，避免每帧重算。
  List<Polygon> _selectedHighlightPolygons(MapAtlas? atlas, AppColors c) {
    final name = _selectedProvince;
    if (name == null || atlas == null) return const [];
    if (_cachedPolyProvince == name &&
        identical(_cachedPolyAtlas, atlas) &&
        _cachedPolyAccent == c.accent) {
      return _cachedHighlightPolys;
    }
    final shape = atlas.provinces[name];
    if (shape == null) return const [];

    // 先估算各环外接框面积，忽略不到主陆地 0.8% 的细碎离岸小岛环
    var maxBoxArea = 0.0;
    final ringAreas = <double>[];
    for (final ring in shape.rings) {
      final count = ring.length ~/ 2;
      if (count < 3) {
        ringAreas.add(0);
        continue;
      }
      var minX = ring[0], maxX = ring[0], minY = ring[1], maxY = ring[1];
      for (var i = 1; i < count; i++) {
        final x = ring[i * 2], y = ring[i * 2 + 1];
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
      final a = (maxX - minX) * (maxY - minY);
      ringAreas.add(a);
      if (a > maxBoxArea) maxBoxArea = a;
    }

    final polygons = <Polygon>[];
    final minKeep = maxBoxArea * 0.008;
    for (var rIdx = 0; rIdx < shape.rings.length; rIdx++) {
      final ring = shape.rings[rIdx];
      final count = ring.length ~/ 2;
      if (count < 3 || ringAreas[rIdx] < minKeep) continue;
      final step = count > 140 ? (count / 120).ceil() : 1;
      final pts = <LatLng>[];
      for (var i = 0; i < count; i += step) {
        final g = unprojectMapToGeo(Offset(ring[i * 2], ring[i * 2 + 1]));
        pts.add(LatLng(g.$1, g.$2));
      }
      if (pts.length < 3) continue;
      polygons.add(
        Polygon(
          points: pts,
          color: c.accent.withValues(alpha: 0.07),
          borderColor: c.accentDeep.withValues(alpha: 0.72),
          borderStrokeWidth: 2.0,
        ),
      );
    }
    _cachedPolyProvince = name;
    _cachedPolyAtlas = atlas;
    _cachedPolyAccent = c.accent;
    _cachedHighlightPolys = polygons;
    return polygons;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final atlas = _atlas;
    final bottom = MediaQuery.paddingOf(context).bottom;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(child: _buildMapLayer(atlas, size, c, dark)),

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
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMapLayer(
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
            _stopGeoFly();
          }
        },
      ),
      children: [
        // 高清底图下方极轻量抽稀陆地轮廓（瓦片加载前或无网时平滑防露底，单帧 <0.05ms）
        if (_underlayLandPath != null)
          Builder(
            builder: (context) {
              final camera = MapCamera.of(context);
              final scale = camera.getWorldWidthAtZoom() / _atlasWorldWidth;
              final center = projectGeoToMap(
                camera.center.latitude,
                camera.center.longitude,
              );
              final origin = viewport.center(Offset.zero) - center * scale;
              return IgnorePointer(
                child: CustomPaint(
                  size: viewport,
                  painter: _UnderlayLandPainter(
                    landPath: _underlayLandPath!,
                    origin: origin,
                    scale: scale,
                    dark: dark,
                  ),
                ),
              );
            },
          ),
        ValueListenableBuilder<int>(
          valueListenable: _cacheRevision,
          builder: (_, revision, _) =>
              _StreetTiles(key: ValueKey(revision), flying: _flying),
        ),

        // 选中省份柔和边界高亮（飞行动画落定后再显现，避免飞行中逐帧重剖分海岛与锯齿海岸线）
        if (_selectedProvince != null && atlas != null && !_flying.value)
          PolygonLayer(polygons: _selectedHighlightPolygons(atlas, c)),

        // 动态屏幕像素聚合照片气泡层（大跨度飞行途中冻结裂变并平移跟随，落定一次性精准展开）
        Builder(
          builder: (ctx) {
            final camera = MapCamera.of(ctx);
            final List<_MapCluster> clusters;
            if (_flying.value && _lastOnlineClusters.isNotEmpty) {
              clusters = _reprojectFrozenClusters(
                viewport,
                camera.latLngToScreenOffset,
              );
            } else {
              clusters = _clusterByScreen(
                viewport,
                (pin) => camera.latLngToScreenOffset(pin.latLng),
              );
              _lastOnlineClusters = clusters;
            }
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
                              color: Color(0x2E000000),
                              blurRadius: 4,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8.5),
                          child: MediaThumb(
                            item: cluster.lead.cover,
                            size: 112,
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

/// 高清瓦片底部的极轻量陆地轮廓垫底：单次 drawPath 绘制抽稀陆地轮廓，
/// 避免瓦片加载中或断网时出现纯色露底，单帧开销 < 0.05ms。
class _UnderlayLandPainter extends CustomPainter {
  const _UnderlayLandPainter({
    required this.landPath,
    required this.origin,
    required this.scale,
    required this.dark,
  });

  final ui.Path landPath;
  final Offset origin;
  final double scale;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(scale);
    canvas.drawPath(
      landPath,
      Paint()
        ..color = dark ? const Color(0xFF23252A) : const Color(0xFFDDEBD0)
        ..style = PaintingStyle.fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_UnderlayLandPainter oldDelegate) =>
      !identical(oldDelegate.landPath, landPath) ||
      oldDelegate.origin != origin ||
      oldDelegate.scale != scale ||
      oldDelegate.dark != dark;
}
