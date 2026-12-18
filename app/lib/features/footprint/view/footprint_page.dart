import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/index_progress.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/media_thumb.dart';
import '../widgets/journey_timeline.dart';

/// 足迹 —— 按地理位置聚合，可连续下滑的旅程轴 + 地图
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
  bool _mapMode = false;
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
      final limit = DeviceProfile.lowEnd ? 800 : 3000;
      final regions = await _repo.scan(
        scanLimit: limit,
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        PageHeader(
          title: '足迹',
          subtitle: _loading
              ? '正在读取照片位置'
              : '${_regions.length} 个地区 · ${_fmt(_totalPhotos + _totalVideos)} 个回忆',
          badge: !_loading,
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Row(
            children: [
              _Segmented(
                on: _mapMode,
                onChanged: (v) => setState(() => _mapMode = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(child: _buildBody(c)),
      ],
    );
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
          hint: '根据照片中的位置信息整理旅程',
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
                '照片里没有位置信息，或\n还没在同一个地方拍够 2 张',
                style: AppText.sub(c),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              GestureDetector(
                onTap: _scan,
                child: Text(
                  '重新扫描',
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

    return _mapMode ? _buildMap(c) : JourneyTimeline(regions: _regions);
  }

  Widget _buildMap(AppColors c) {
    // 计算经纬度范围，做等距投影
    var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
    for (final r in _regions) {
      minLat = r.lat < minLat ? r.lat : minLat;
      maxLat = r.lat > maxLat ? r.lat : maxLat;
      minLng = r.lng < minLng ? r.lng : minLng;
      maxLng = r.lng > maxLng ? r.lng : maxLng;
    }
    // 留边距，避免单点时除零
    final latSpan = (maxLat - minLat).clamp(1.0, 90.0);
    final lngSpan = (maxLng - minLng).clamp(1.0, 180.0);

    return LayoutBuilder(
      builder: (context, box) {
        return Stack(
          children: [
            // 地图底
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      c.accent.withValues(alpha: 0.10),
                      c.paper,
                      c.accent.withValues(alpha: 0.06),
                    ],
                  ),
                ),
              ),
            ),
            // 网格线
            Positioned.fill(
              child: CustomPaint(
                painter: _GridPainter(color: c.ink.withValues(alpha: 0.06)),
              ),
            ),
            // 点位
            for (final r in _regions)
              Positioned(
                left: 26 + (r.lng - minLng) / lngSpan * (box.maxWidth - 52),
                top: 20 + (maxLat - r.lat) / latSpan * (box.maxHeight - 80),
                child: _MapPin(region: r),
              ),
            // 左上角说明
            Positioned(
              left: AppSpace.pageH,
              bottom: 16,
              child: GlassCard(
                radius: 12,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  '共 ${_regions.length} 个地区',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: c.ink2,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MapPin extends StatelessWidget {
  const _MapPin({required this.region});
  final FootprintRegion region;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: c.ink,
            borderRadius: BorderRadius.circular(9),
            boxShadow: [
              BoxShadow(
                color: c.shadow.withValues(alpha: 0.4),
                blurRadius: 12,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Text(
            '${region.total}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: c.paper,
            ),
          ),
        ),
        const SizedBox(height: 3),
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [
              BoxShadow(
                color: c.shadow.withValues(alpha: 0.35),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: region.coverItems.isNotEmpty
                ? MediaThumb(
                    item: region.coverItems.first,
                    size: DeviceProfile.thumbCover,
                  )
                : ColoredBox(color: c.accent.withValues(alpha: 0.2)),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          region.name,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: c.ink2,
          ),
        ),
      ],
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1;
    const step = 56.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) => old.color != color;
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: 16,
      padding: const EdgeInsets.all(4),
      child: SizedBox(
        height: 38,
        width: 150,
        child: Row(
          children: [
            _seg(context, '足迹', !on, () => onChanged(false)),
            _seg(context, '地图', on, () => onChanged(true)),
          ],
        ),
      ),
    );
  }

  Widget _seg(
    BuildContext context,
    String label,
    bool active,
    VoidCallback tap,
  ) {
    final c = context.c;
    return Expanded(
      child: GestureDetector(
        onTap: tap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: active ? c.ink : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: active ? c.paper : c.ink2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
