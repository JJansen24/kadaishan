part of 'journey_map.dart';

/// 日序连线只用真实拍摄坐标，不把城市中心当成拍摄点。
class TripRouteMap extends StatefulWidget {
  const TripRouteMap({super.key, required this.stops});
  final List<(int, GeoPoint)> stops;
  @override
  State<TripRouteMap> createState() => _TripRouteMapState();
}

class _TripRouteMapState extends State<TripRouteMap> {
  final _still = ValueNotifier(true);
  Animation<double>? _route;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route?.removeStatusListener(_syncRoute);
    _route = ModalRoute.of(context)?.animation;
    _route?.addStatusListener(_syncRoute);
    _syncRoute(_route?.status ?? AnimationStatus.completed);
  }

  void _syncRoute(AnimationStatus status) {
    _still.value = status != AnimationStatus.completed;
  }

  late final points = widget.stops.map((stop) {
    final coord = wgs84ToGcj02(stop.$2.$1, stop.$2.$2);
    return LatLng(coord.$1, coord.$2);
  }).toList();
  @override
  void dispose() {
    _route?.removeStatusListener(_syncRoute);
    _still.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bounds = LatLngBounds.fromPoints(points);
    final same = bounds.north == bounds.south && bounds.east == bounds.west;
    return FlutterMap(
      options: MapOptions(
        initialCenter: points.first,
        initialZoom: 12,
        initialCameraFit: same
            ? null
            : CameraFit.bounds(
                bounds: bounds,
                padding: const EdgeInsets.all(36),
                maxZoom: 13,
              ),
        backgroundColor: context.c.paper2,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.none,
        ),
      ),
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _cacheRevision,
          builder: (_, r, _) => _StreetTiles(key: ValueKey(r), flying: _still),
        ),
        Builder(
          builder: (context) {
            final camera = MapCamera.of(context);
            final dots = points.map(camera.latLngToScreenOffset).toList();
            return TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 1450),
              curve: Curves.easeInOutCubic,
              builder: (_, t, _) => CustomPaint(
                size: Size.infinite,
                painter: _TripLine(dots, widget.stops, t, context.c),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _TripLine extends CustomPainter {
  const _TripLine(this.dots, this.stops, this.t, this.colors);
  final List<Offset> dots;
  final List<(int, GeoPoint)> stops;
  final double t;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final end = t * (dots.length - 1);
    final path = ui.Path()..moveTo(dots.first.dx, dots.first.dy);
    for (var i = 1; i < dots.length && i - 1 < end; i++) {
      final p = Offset.lerp(dots[i - 1], dots[i], (end - i + 1).clamp(0, 1))!;
      path.lineTo(p.dx, p.dy);
    }
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      path,
      line
        ..color = Colors.black45
        ..strokeWidth = 6,
    );
    canvas.drawPath(
      path,
      line
        ..color = colors.accent
        ..strokeWidth = 3.5,
    );
    final drawn = <Offset>[];
    for (var i = 0; i <= end.floor(); i++) {
      final p = dots[i];
      if (drawn.any((prev) => (prev - p).distance < 26)) continue;
      drawn.add(p);
      canvas.drawCircle(p, 13, Paint()..color = Colors.white);
      canvas.drawCircle(p, 11.5, Paint()..color = const Color(0xff202020));
      final text = TextPainter(
        text: TextSpan(
          text: '${stops[i].$1}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, p - Offset(text.width / 2, text.height / 2));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_TripLine old) =>
      old.t != t || old.dots != dots || old.colors != colors;
}
