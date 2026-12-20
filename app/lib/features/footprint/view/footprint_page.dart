import 'package:material_ui/material_ui.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/footprint_repository.dart';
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
  String? _error;
  bool _started = false;
  bool _cleared = false;
  bool _locationAsked = false;
  int _run = 0;

  @override
  void dispose() {
    _repo.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void didUpdateWidget(FootprintPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible && !_started) _scan();
  }

  Future<void> _scan() async {
    if (_started && _loading) return;
    final run = ++_run;

    _started = true;
    setState(() {
      _loading = true;
      _cleared = false;
      _error = null;
    });
    try {
      const permission = MediaPermissionService();
      var access = await permission.currentForFootprint();
      if (!mounted || run != _run) return;
      if (!access.canRead && !widget.visible) {
        _started = false;
        return;
      }
      if (!access.canRead) {
        access = await permission.requestForFootprint();
      } else if (!_locationAsked && widget.visible) {
        // getPermissionState 只检查媒体权限；媒体已授权时仍需补请求
        // ACCESS_MEDIA_LOCATION，否则读取 EXIF / 视频坐标会全部失败。
        _locationAsked = true;
        access = await permission.requestForFootprint();
      }
      if (!mounted || run != _run) return;
      if (!access.canRead) throw Exception('请在系统设置中允许读取照片位置');

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('journey_pending', true);
      if (!mounted || run != _run) return;
      final regions = await _repo.scan(
        onSnapshot: (value) {
          if (!mounted ||
              run != _run ||
              (_regions.isNotEmpty && value.length < _regions.length)) {
            return;
          }
          if (widget.visible) {
            setState(() => _regions = value);
          } else {
            _regions = value;
          }
        },
      );
      if (!mounted || run != _run) return;
      await prefs.remove('journey_pending');
      if (!mounted || run != _run) return;
      setState(() {
        _regions = regions;
        _loading = false;
      });
      // 媒体权限有了但位置权限没给时，所有文件都会读取失败。
      // 允许下次进入足迹时重新扫描并补请求位置权限。
      if (regions.isEmpty &&
          _repo.inspected > 0 &&
          _repo.unreadable >= _repo.inspected) {
        _started = false;
      }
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
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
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
                              ? (_regions.isEmpty
                                    ? '正在发现旅程'
                                    : '${_regions.length} 个地区 · 正在更新')
                              : '走过 ${_regions.length} 个地区  ·  ${_fmt(_totalPhotos + _totalVideos)} 个回忆',
                          style: AppText.sub(c).copyWith(
                            color: c.ink2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '足迹选项',
                    icon: Icon(Icons.more_horiz_rounded, color: c.ink),
                    onSelected: (action) async {
                      if (action == 'refresh') {
                        await _refresh();
                      } else {
                        await _clearIndex();
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'refresh',
                        enabled: !_loading,
                        child: Text(_loading ? '正在更新' : '检查新照片和视频'),
                      ),
                      const PopupMenuItem(
                        value: 'clear',
                        child: Text('清除本机足迹索引'),
                      ),
                    ],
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

  Future<void> _clearIndex() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除足迹索引？'),
        content: const Text('停止位置扫描并清除本机保存的地区记录。照片和视频原件不受影响，之后可重新建立索引。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    ++_run;
    _repo.cancel();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('journey_pending');
      await _repo.clear();
      if (mounted) {
        setState(() {
          _regions = [];
          _cleared = true;
          _error = null;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '清除索引失败，请重试';
        });
      }
    }
  }

  Future<void> _refresh() {
    _locationAsked = false;
    return _scan();
  }

  String _fmt(int n) => n.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );

  Widget _buildBody(AppColors c) {
    if (_loading && _regions.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.travel_explore_rounded, size: 44, color: c.accentDeep),
            const SizedBox(height: 14),
            Text('正在寻找拍摄地点', style: AppText.h1Small(c).copyWith(fontSize: 19)),
            const SizedBox(height: 8),
            Text('可以先去整理照片，足迹会自动出现', style: AppText.sub(c)),
          ],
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
                onTap: _refresh,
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
      final locationBlocked =
          _repo.inspected > 0 && _repo.unreadable >= _repo.inspected;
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
                  locationBlocked
                      ? Icons.location_off_outlined
                      : Icons.place_outlined,
                  size: 36,
                  color: c.accentDeep,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                _cleared
                    ? '足迹索引已清除'
                    : locationBlocked
                    ? '读取不到照片位置'
                    : '还没有足迹',
                style: AppText.h1Small(c).copyWith(fontSize: 22),
              ),
              const SizedBox(height: 10),
              Text(
                _cleared
                    ? '原件仍保留在手机相册中'
                    : locationBlocked
                    ? '需要允许访问照片位置信息，\n请在系统设置中开启后重新扫描。'
                    : _repo.unreadable > 0
                    ? '部分文件无法读取，请检查相册权限。'
                    : '未找到带位置的照片或视频，\n可检查相机是否保存拍摄地点。',
                style: AppText.sub(c),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              GestureDetector(
                onTap: _refresh,
                child: Text(
                  locationBlocked ? '重新授权并扫描' : '重新扫描',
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

    return JourneyTimeline(regions: _regions, onRefresh: _refresh);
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
