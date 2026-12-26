import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/user_preferences.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../data/repositories/memories_repository.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/app_ui.dart';
import '../widgets/journey_map.dart';
import '../widgets/journey_timeline.dart';
import '../widgets/past_years_view.dart';

/// 足迹 —— 按地理位置聚合，可连续下滑的旅程轴
class FootprintPage extends StatefulWidget {
  const FootprintPage({super.key, this.visible = false, this.onCommit});

  final bool visible;
  final Future<int> Function(List<String>)? onCommit;

  @override
  State<FootprintPage> createState() => _FootprintPageState();
}

class _FootprintPageState extends State<FootprintPage>
    with SingleTickerProviderStateMixin {
  final _repo = FootprintRepository();

  List<FootprintRegion> _regions = [];
  bool _loading = true;
  String? _error;
  bool _started = false;
  bool _cleared = false;
  bool _locationAsked = false;
  bool _mapMode = false;
  bool _pendingMapMode = false;
  bool _mapMounted = false;
  ui.FragmentShader? _cloudShader;
  ui.Image? _weather;

  Future<void> _prepareClouds() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/cloud_flight.frag',
      );
      final bytes = await rootBundle.load('assets/clouds/atmosphere.png');
      final codec = await ui.instantiateImageCodec(
        Uint8List.sublistView(bytes),
      );
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        _weather = frame.image;
        _cloudShader = program.fragmentShader()
          ..setImageSampler(0, frame.image);
      } finally {
        codec.dispose();
      }
    } catch (error) {
      debugPrint('Cloud shader unavailable: $error');
    }
  }

  bool _pastMode = false;
  late DateTime _pastAnchor = DateTime(
    2024,
    DateTime.now().month,
    DateTime.now().day,
  );
  String _pastSummary = '正在翻找往年回忆';
  int _run = 0;

  late final AnimationController _cloudCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1040),
  )..addListener(_onCloudTick);

  void _onCloudTick() {
    final map = _cloudCtrl.value >= .5;
    if (_mapMode != map) setState(() => _mapMode = map);
  }

  void _switchMode(bool toMap) {
    if (_pendingMapMode == toMap) return;
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    setState(() {
      _pendingMapMode = toMap;
      _mapMounted |= toMap;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _cloudCtrl.value = toMap ? 1 : 0;
    } else if (toMap) {
      _cloudCtrl.forward();
    } else {
      _cloudCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _cloudShader?.dispose();
    _weather?.dispose();
    _cloudCtrl.dispose();
    _repo.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_prepareClouds());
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
      if (regions.isNotEmpty) warmupFootprintMap();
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

  void _stepPastDay(int delta) {
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    setState(() {
      final next = _pastAnchor.add(Duration(days: delta));
      _pastAnchor = DateTime(2024, next.month, next.day);
    });
  }

  Future<void> _pickPastDate() async {
    final picked = await showMonthDaySheet(
      context,
      initialMonth: _pastAnchor.month,
      initialDay: _pastAnchor.day,
    );
    if (picked != null && mounted) {
      setState(() => _pastAnchor = DateTime(2024, picked.$1, picked.$2));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final showMap = !_pastMode && _mapMode && _regions.isNotEmpty;
    final titleText = _pastMode
        ? '往年'
        : showMap
        ? '地图'
        : '足迹';
    final subText = _pastMode
        ? _pastSummary
        : _loading
        ? (_regions.isEmpty ? '正在发现旅程' : '${_regions.length} 个地区 · 正在更新')
        : '走过 ${_regions.length} 个地区  ·  ${_fmt(_totalPhotos + _totalVideos)} 个回忆';

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 14, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppTitleDropdown<bool>(
                  tooltip: '切换足迹与往年',
                  title: titleText,
                  fontSize: 32,
                  onSelected: (toPast) {
                    if (_pastMode == toPast) return;
                    setState(() => _pastMode = toPast);
                  },
                  options: [
                    AppMenuOption(
                      value: false,
                      label: _mapMode ? '地图' : '足迹',
                      icon: _mapMode
                          ? Icons.map_outlined
                          : Icons.explore_outlined,
                      selected: !_pastMode,
                    ),
                    AppMenuOption(
                      value: true,
                      label: '往年',
                      icon: Icons.history_rounded,
                      selected: _pastMode,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sub(c)
                      .copyWith(color: c.ink2, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          if (_pastMode)
            DayStepperPill(
              month: _pastAnchor.month,
              day: _pastAnchor.day,
              onStep: _stepPastDay,
              onTapDate: _pickPastDate,
            )
          else ...[
            if (_regions.isNotEmpty) ...[
              _ModeToggle(mapMode: _pendingMapMode, onChanged: _switchMode),
              const SizedBox(width: 8),
            ],
            AppIconDropdown<String>(
              tooltip: '足迹选项',
              icon: Icons.more_horiz_rounded,
              onSelected: (action) async {
                if (action == 'refresh') {
                  await _refresh();
                } else {
                  await _clearIndex();
                }
              },
              options: [
                AppMenuOption(
                  value: 'refresh',
                  label: _loading ? '正在更新' : '检查新照片和视频',
                  icon: Icons.refresh_rounded,
                  enabled: !_loading,
                ),
                const AppMenuOption(
                  value: 'clear',
                  label: '清除本机足迹索引',
                  icon: Icons.delete_sweep_outlined,
                  destructive: true,
                ),
              ],
            ),
          ],
        ],
      ),
    );

    final bool keepMapAlive = _mapMounted && _regions.isNotEmpty;
    // 无文本、无语义的同字号占位框：随系统字体缩放自适应与顶栏完全一致的高度，同时绝不产生重复节点。
    final Widget headerSpacer = ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 12, 14, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '',
              style: AppText.h1Small(c).copyWith(
                fontSize: 32,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 3),
            Text('', style: AppText.sub(c)),
          ],
        ),
      ),
    );
    final Widget timelineView = DecoratedBox(
      decoration: dark
          ? BoxDecoration(color: c.paper)
          : const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xffdef3ef),
                  Color(0xfff8f7ee),
                  Color(0xffe1eff8),
                ],
              ),
            ),
      child: CustomPaint(
        painter: _Hills(dark: dark),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            headerSpacer,
            Expanded(child: _buildBody(c)),
          ],
        ),
      ),
    );

    final Widget content = _pastMode
        ? DecoratedBox(
            decoration: dark
                ? BoxDecoration(color: c.paper)
                : const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xffdef3ef),
                        Color(0xfff8f7ee),
                        Color(0xffe1eff8),
                      ],
                    ),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                headerSpacer,
                Expanded(
                  child: PastYearsView(
                    month: _pastAnchor.month,
                    day: _pastAnchor.day,
                    repository: const MemoriesRepository(),
                    onCommit: widget.onCommit,
                    onPickDate: (m, d) =>
                        setState(() => _pastAnchor = DateTime(2024, m, d)),
                    onSummaryChanged: (text) {
                      if (mounted && _pastSummary != text) {
                        setState(() => _pastSummary = text);
                      }
                    },
                  ),
                ),
              ],
            ),
          )
        : IndexedStack(
            index: showMap ? 1 : 0,
            children: [
              timelineView,
              if (keepMapAlive)
                Stack(
                  fit: StackFit.expand,
                  children: [
                    JourneyMap(
                      regions: _regions,
                      onRefresh: _refresh,
                      onCommit: widget.onCommit,
                      topInset: 82,
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: IgnorePointer(
                        child: Container(
                          height: 126,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                (dark ? c.paper : const Color(0xFFF3F8F5))
                                    .withValues(alpha: 0.90),
                                (dark ? c.paper : const Color(0xFFF3F8F5))
                                    .withValues(alpha: 0.52),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          );

    // 关键：1) 缩放内容层套 ClipRect 严密裁剪在容器内，杜绝放大 1.19x 时内容冲入状态栏或溢出底栏；
    //      2) 顶部标题栏固定在缩放层与云层之上原地不动，穿云切换期间绝不飘出画面穿帮。
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: c.paper),
          AnimatedBuilder(
            animation: _cloudCtrl,
            builder: (_, child) {
              final p = _cloudCtrl.value;
              final distance = 1 - (2 * p - 1).abs();
              final zoom = distance * distance * (p < .5 ? -.075 : .19);
              return Transform.scale(scale: 1 + zoom, child: child);
            },
            child: RepaintBoundary(child: content),
          ),
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: CloudVeilPainter(_cloudCtrl, _cloudShader, dark),
              ),
            ),
          ),
          Positioned(left: 0, right: 0, top: 0, child: header),
        ],
      ),
    );
  }

  Future<void> _clearIndex() async {
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: '清除足迹索引？',
      message: '停止位置扫描并清除本机保存的地区记录。\n照片和视频原件不受影响，之后可重新建立索引。',
      icon: Icons.delete_sweep_outlined,
      cancelLabel: '取消',
      confirmLabel: '清除',
      destructive: true,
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

    return JourneyTimeline(
      regions: _regions,
      onRefresh: _refresh,
      onCommit: widget.onCommit,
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
      paint.color = (dark ? const Color(0xff555555) : const Color(0xff368799))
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

/// Both directions share a single camera path. The page swap at .5 is
/// inside the fully opaque part of the cloud, even when a frame is skipped.
class CloudVeilPainter extends CustomPainter {
  CloudVeilPainter(this.flight, this.shader, this.dark)
    : super(repaint: flight);
  final Animation<double> flight;
  final ui.FragmentShader? shader;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final t = flight.value;
    if (t <= 0 || t >= 1 || size.isEmpty) return;
    final rect = Offset.zero & size;
    final effect = shader;
    if (effect == null) {
      final depth = (1 - (2 * t - 1).abs()) / .9;
      final color = dark ? const Color(0xff454c58) : const Color(0xffe3ebf3);
      canvas.drawRect(
        rect,
        Paint()
          ..color = color.withValues(
            alpha: Curves.easeInOut.transform(depth.clamp(0, 1)),
          ),
      );
      return;
    }
    effect
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, t)
      ..setFloat(3, dark ? 1 : 0);
    canvas.drawRect(rect, Paint()..shader = effect);
  }

  @override
  bool shouldRepaint(CloudVeilPainter old) =>
      old.dark != dark || old.shader != shader || old.flight != flight;
}

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({required this.mapMode, required this.onChanged});

  final bool mapMode;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final pillBg = dark ? c.popover : Colors.white.withValues(alpha: 0.85);
    final activeBg = dark ? c.accent : const Color(0xFF172E29);
    final activeFg = dark ? c.accentText : Colors.white;

    Widget item(String text, bool selected, VoidCallback tap) =>
        GestureDetector(
          onTap: tap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? activeFg : c.ink2,
              ),
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: pillBg,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: c.rim),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: 0.14),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item('足迹', !mapMode, () => onChanged(false)),
          item('地图', mapMode, () => onChanged(true)),
        ],
      ),
    );
  }
}
