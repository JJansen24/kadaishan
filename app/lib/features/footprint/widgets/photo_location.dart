part of 'journey_map.dart';

Future<void> openPhotoLocation(
  BuildContext context,
  MediaItem item,
  GeoPoint point,
  String place,
  String date,
  Rect source,
) {
  final reduced = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 390),
    pageBuilder: (_, animation, _) =>
        _PhotoLocation(item, point, place, date, source, animation),
    transitionBuilder: (_, _, _, child) => child,
  );
}

class _PhotoLocation extends StatefulWidget {
  const _PhotoLocation(
    this.item,
    this.point,
    this.place,
    this.date,
    this.source,
    this.animation,
  );
  final MediaItem item;
  final GeoPoint point;
  final String place, date;
  final Rect source;
  final Animation<double> animation;
  @override
  State<_PhotoLocation> createState() => _PhotoLocationState();
}

class _PhotoLocationState extends State<_PhotoLocation> {
  final _repo = FootprintRepository();
  final _flying = ValueNotifier(false);
  final _map = MapController();
  bool _scanning = false;
  bool _ready = false, _attached = false;
  late final _flight = widget.animation.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  late final _panelMotion = Tween(begin: const Offset(0, 1), end: Offset.zero)
      .chain(
        CurveTween(curve: const Interval(.08, 1, curve: Curves.easeOutCubic)),
      )
      .animate(widget.animation);

  @override
  void initState() {
    super.initState();
    _ready = widget.animation.isCompleted;
    widget.animation.addStatusListener(_status);
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_ready) {
      // 等位置转场落定才挂载 FlutterMap，避免加载与解码瓦片抢占滑动画面。
      setState(() => _ready = true);
    }
    if (status == AnimationStatus.reverse) _flying.value = true;
  }

  int _run = 0;
  late final LatLng _center = () {
    final p = wgs84ToGcj02(widget.point.$1, widget.point.$2);
    return LatLng(p.$1, p.$2);
  }();

  @override
  void dispose() {
    widget.animation.removeStatusListener(_status);
    _repo.cancel();
    _flying.dispose();
    _map.dispose();
    super.dispose();
  }

  Future<void> _openMap() async {
    try {
      await const MethodChannel('cn.fanpian/actions').invokeMethod<void>(
        'map',
        {'lat': widget.point.$1, 'lng': widget.point.$2},
      );
    } catch (_) {
      if (mounted) showAppToast(context, '没有找到能打开此位置的地图应用');
    }
  }

  Future<void> _nearby() async {
    final run = ++_run;
    setState(() => _scanning = true);
    try {
      final regions = await _repo.scan();
      if (!mounted || run != _run) return;
      final result = _repo.nearby(regions, widget.point, widget.item.id);
      if (result == null) {
        showAppToast(context, '附近 500 米内没有找到其他带位置的照片或视频');
        return;
      }
      await openFootprintVisit(context, result, 0, null, () async {});
    } catch (_) {
      if (mounted && run == _run) {
        showAppToast(context, '暂时无法读取附近照片，请检查相册权限');
      }
    } finally {
      if (mounted && run == _run) setState(() => _scanning = false);
    }
  }

  Widget _pin() {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(13),
          child: MediaThumb(
            item: widget.item,
            size: 200,
            showVideoBadge: false,
          ),
        ),
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final c = context.c;
    return Material(
      color: c.sheet,
      shape: c.sheetShape(34),
      clipBehavior: Clip.antiAlias,
      elevation: 8,
      child: ListView(
        physics: const ClampingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          22,
          12,
          22,
          MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          Center(
            child: Container(
              height: 4,
              width: 40,
              decoration: BoxDecoration(
                color: c.ink3.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(widget.place, style: AppText.h1Small(c)),
          const SizedBox(height: 6),
          Text(widget.date, style: AppText.sub(c)),
          const SizedBox(height: 20),
          Material(
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: c.glassLine),
            ),
            color: c.popover,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.near_me_outlined, color: c.accentDeep),
                  title: const Text('在地图应用中打开'),
                  subtitle: Text(
                    '${widget.point.$1.toStringAsFixed(5)}, ${widget.point.$2.toStringAsFixed(5)}',
                  ),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 19),
                  onTap: _openMap,
                ),
                Divider(height: 1, indent: 56, color: c.glassLine),
                ListTile(
                  leading: Icon(
                    Icons.collections_outlined,
                    color: c.accentDeep,
                  ),
                  title: Text(_scanning ? '查找中，点按取消' : '查看附近照片'),
                  subtitle: const Text('拍摄点周围 500 米 · 包含视频'),
                  trailing: _scanning
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: _scanning
                      ? () {
                          _run++;
                          _repo.cancel();
                          setState(() => _scanning = false);
                        }
                      : _nearby,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text('根据文件记录的拍摄地点查找，无需开启实时定位。', style: AppText.sub(c)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final top = MediaQuery.paddingOf(context).top;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = box.biggest;
          final height = (343 + MediaQuery.paddingOf(context).bottom).clamp(
            size.height * .40,
            size.height * .62,
          );
          final visible = size.height - height;
          final center = Offset(size.width / 2, top + (visible - top) / 2);
          return Stack(
            fit: StackFit.expand,
            children: [
              FadeTransition(
                opacity: widget.animation.drive(
                  CurveTween(
                    curve: const Interval(0, .8, curve: Curves.easeOut),
                  ),
                ),
                child: ColoredBox(
                  color: c.paper,
                  child: Stack(
                    children: [
                      if (_ready)
                        Positioned(
                          top: top,
                          left: 0,
                          right: 0,
                          height: math.max(1, visible - top),
                          child: RepaintBoundary(
                            child: FlutterMap(
                              mapController: _map,
                              options: MapOptions(
                                onMapReady: () => _attached = true,
                                initialCenter: _center,
                                initialZoom: 15,
                                minZoom: 3,
                                maxZoom: _maxMapZoom.toDouble(),
                                backgroundColor: c.paper2,
                                interactionOptions: const InteractionOptions(
                                  flags:
                                      InteractiveFlag.all &
                                      ~InteractiveFlag.rotate,
                                ),
                              ),
                              children: [
                                _StreetTiles(flying: _flying),
                                MarkerLayer(
                                  markers: [
                                    Marker(
                                      point: _center,
                                      width: 66,
                                      height: 66,
                                      child: AnimatedBuilder(
                                        animation: widget.animation,
                                        builder: (_, child) => Visibility(
                                          visible: widget.animation.isCompleted,
                                          child: child!,
                                        ),
                                        child: _pin(),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      Positioned(
                        top: top + 10,
                        right: 14,
                        child: GlassIconButton(
                          icon: Icons.close_rounded,
                          tooltip: '关闭拍摄地图',
                          onTap: () => Navigator.pop(context),
                        ),
                      ),
                      Positioned(
                        top: top + 10,
                        left: 14,
                        child: GlassIconButton(
                          icon: Icons.my_location_rounded,
                          tooltip: '回到拍摄地点',
                          onTap: _ready
                              ? () {
                                  if (_attached) _map.move(_center, 15);
                                }
                              : null,
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: height,
                        child: SlideTransition(
                          position: _panelMotion,
                          child: DragDismiss(
                            child: RepaintBoundary(child: _panel(context)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 只变换同一棵缩略图子树，不在每一帧重新布局图片或地图。
              IgnorePointer(
                child: Center(
                  child: AnimatedBuilder(
                    animation: _flight,
                    child: RepaintBoundary(
                      child: SizedBox.square(dimension: 66, child: _pin()),
                    ),
                    builder: (_, child) {
                      if (widget.animation.isCompleted) {
                        return const SizedBox.shrink();
                      }
                      final t = _flight.value;
                      final position =
                          widget.animation.status == AnimationStatus.reverse &&
                              _attached
                          ? _map.camera.latLngToScreenOffset(_center) +
                                Offset(0, top)
                          : center;
                      if (!(Offset.zero & Size(size.width, visible)).contains(
                        position,
                      )) {
                        return const SizedBox.shrink();
                      }
                      return Transform.translate(
                        offset:
                            Offset.lerp(widget.source.center, position, t)! -
                            size.center(Offset.zero),
                        child: Transform.scale(
                          scale: ui.lerpDouble(widget.source.width / 66, 1, t)!,
                          child: child,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
