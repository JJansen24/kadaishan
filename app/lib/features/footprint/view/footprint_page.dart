import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../widgets/index_progress.dart';
import '../../../widgets/glass.dart';
import '../../../data/services/media_permission_service.dart';
import '../widgets/journey_timeline.dart';

/// 足迹 —— 按地理位置聚合，可连续下滑的旅程轴
class FootprintPage extends StatefulWidget {
  const FootprintPage({super.key, this.visible = false});

  final bool visible;

  @override
  State<FootprintPage> createState() => _FootprintPageState();
}

class _FootprintPageState extends State<FootprintPage> {
  final _repo = FootprintRepository();

  List<FootprintRegion> _regions = [];
  bool _loading = true;
  int _limit = DeviceProfile.lowEnd ? 800 : 3000;
  String? _error;
  final _counts = ValueNotifier((done: 0, total: 0));
  bool _started = false;
  int _run = 0;

  @override
  void dispose() {
    _repo.cancel();
    _counts.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.visible) _scan();
  }

  @override
  void didUpdateWidget(FootprintPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && _loading) {
      _run++;
      _repo.cancel();
      _started = false;
    }
    if (widget.visible && !oldWidget.visible && !_started) _scan();
  }

  Future<void> _scan() async {
    if (_started && _loading) return;
    final run = ++_run;
    _counts.value = (done: 0, total: 0);
    _started = true;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      const permission = MediaPermissionService();
      var access = await permission.currentForFootprint();
      if (!mounted || run != _run) return;
      if (!access.canRead) access = await permission.requestForFootprint();
      if (!mounted || run != _run) return;
      if (!access.canRead) throw Exception('请在系统设置中允许读取照片位置');

      final regions = await _repo.scan(
        scanLimit: _limit,
        onProgress: (done, total) {
          if (mounted && run == _run) {
            _counts.value = (done: done, total: total);
          }
        },
      );
      if (!mounted || run != _run) return;
      setState(() {
        _regions = regions;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  int get _totalPhotos => _regions.fold(0, (s, r) => s + r.photos);
  int get _totalVideos => _regions.fold(0, (s, r) => s + r.videos);

  @override
  Widget build(BuildContext context) {
    final c = context.c;

    final dark = context.isDark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xff123335), Color(0xff172329), Color(0xff193632)]
              : const [Color(0xffdef3ef), Color(0xfff8f7ee), Color(0xffe1eff8)],
        ),
      ),
      child: CustomPaint(
        painter: _Hills(dark: dark),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 12, 70, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '足迹',
                          style: AppText.h1Small(c).copyWith(
                            fontSize: 32,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _loading
                              ? '正在读取拍摄地点'
                              : '走过 ${_regions.length} 个地区  ·  ${_fmt(_totalPhotos + _totalVideos)} 个回忆',
                          style: AppText.sub(c).copyWith(
                            color: c.ink2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_loading)
                    GlassIconButton(
                      onTap: _refresh,
                      tooltip: '重新扫描',
                      icon: Icons.refresh_rounded,
                    ),
                ],
              ),
            ),
            Expanded(child: _buildBody(c)),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() {
    _repo.reset();
    return _scan();
  }

  void _more() {
    _limit += DeviceProfile.lowEnd ? 800 : 3000;
    _scan();
  }

  String _fmt(int n) => n.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );

  Widget _buildBody(AppColors c) {
    if (_loading) {
      return ValueListenableBuilder(
        valueListenable: _counts,
        builder: (context, counts, _) => IndexProgress(
          icon: Icons.place_outlined,
          progress: counts.total == 0 ? 0.0 : counts.done / counts.total,
          label: counts.total == 0
              ? '读取照片位置'
              : '已查看 ${counts.done} / ${counts.total}',
          hint: '仅在本机整理照片和视频的拍摄地点',
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.place_outlined, size: 40, color: c.danger),
              const SizedBox(height: 16),
              Text('读取位置失败', style: AppText.h1Small(c).copyWith(fontSize: 20)),
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(fontSize: 11.5, color: c.ink3),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              GestureDetector(
                onTap: _scan,
                child: Text(
                  '重试',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.accentDeep,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_regions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.place_outlined,
                  size: 36,
                  color: c.accentDeep,
                ),
              ),
              const SizedBox(height: 24),
              Text('还没有足迹', style: AppText.h1Small(c).copyWith(fontSize: 22)),
              const SizedBox(height: 10),
              Text(
                '未找到带位置的照片或视频，\n可检查相机是否保存拍摄地点。',
                style: AppText.sub(c),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              GestureDetector(
                onTap: _repo.hasMore ? _more : _refresh,
                child: Text(
                  _repo.hasMore ? '继续查找更早的足迹' : '重新扫描',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: c.accentDeep,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return JourneyTimeline(
      regions: _regions,
      onRefresh: _refresh,
      onMore: _repo.hasMore ? _more : null,
    );
  }
}

/// 山脊与飞鸟固定在可视区域，列表滚动时不需要解码背景图。
class _Hills extends CustomPainter {
  const _Hills({required this.dark});
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()
      ..color = const Color(0xffffca79).withValues(alpha: dark ? .12 : .31);
    final sun = Offset(.60 * w, 49);
    canvas.drawCircle(sun, 22, paint);
    paint
      ..color = (dark ? Colors.white : const Color(0xff185454)).withValues(
        alpha: .49,
      )
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;
    for (final offset in [
      const Offset(-24, 1),
      const Offset(-9, -8),
      const Offset(3, 6),
    ]) {
      final point = sun + offset;
      canvas.drawPath(
        Path()
          ..moveTo(point.dx, point.dy)
          ..relativeQuadraticBezierTo(4, -2, 7, 2)
          ..relativeQuadraticBezierTo(2, -4, 7, -5),
        paint,
      );
    }
    paint.style = PaintingStyle.fill;
    canvas.save();
    for (var i = 0; i < 3; i++) {
      final y = h * (.75 + i * .09);
      final hill = Path()
        ..moveTo(0, y)
        ..quadraticBezierTo(.21 * w, y - 115, .41 * w, y - 44)
        ..cubicTo(.65 * w, y + 34, .79 * w, y - 118, w, y - 80)
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      paint.color = (dark ? const Color(0xff8abfca) : const Color(0xff368799))
          .withValues(alpha: .05 + i * .027);
      canvas.drawPath(hill, paint);
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Hills oldDelegate) => oldDelegate.dark != dark;
}
