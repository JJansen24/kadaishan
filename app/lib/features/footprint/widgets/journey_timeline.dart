import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';

/// 旅程轴 —— 左侧虚线 + 品牌色节点，每站一个地区
/// 整页连续滚动，末尾内容被底部玻璃栏半遮（刻意，暗示可继续下滑）
class JourneyTimeline extends StatelessWidget {
  const JourneyTimeline({super.key, required this.regions});

  final List<FootprintRegion> regions;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(
        left: AppSpace.pageH,
        right: AppSpace.pageH,
        bottom: 28,
      ),
      child: Stack(
        children: [
          Positioned(
            left: 6.5,
            top: 14,
            bottom: 48,
            child: CustomPaint(
              size: const Size(2, double.infinity),
              painter: _DashPainter(
                color: context.c.ink3.withValues(alpha: 0.45),
              ),
            ),
          ),
          Column(
            children: [
              for (var i = 0; i < regions.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 22),
                  child: _RegionBlock(region: regions[i], index: i),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RegionBlock extends StatelessWidget {
  const _RegionBlock({required this.region, required this.index});

  final FootprintRegion region;
  final int index;

  @override
  Widget build(BuildContext context) {
    final c = context.c;

    return Padding(
      padding: const EdgeInsets.only(left: 34),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: -34,
            top: 6,
            child: _Node(color: c.accent, ring: c.paper),
          ),
          Positioned(
            right: -18,
            top: -26,
            child: Opacity(opacity: 0.95, child: _Landmark(name: region.name)),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                index == 0 ? '01 · 最近' : (index + 1).toString().padLeft(2, '0'),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                  color: c.ink3,
                ),
              ),
              const SizedBox(height: 6),
              Text(region.name, style: AppText.region(c)),
              const SizedBox(height: 8),
              RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                  children: [
                    TextSpan(text: '${_fmt(region.photos)} 张照片'),
                    TextSpan(
                      text: '  ·  ',
                      style: TextStyle(color: c.ink3),
                    ),
                    TextSpan(text: '${region.videos} 个视频'),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${_dateLabel(region.firstVisit)} — ${_dateLabel(region.lastVisit)}',
                style: TextStyle(
                  fontSize: 11,
                  color: c.ink3,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 118,
                child: Row(
                  children: [
                    for (var i = 0; i < region.coverItems.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 9),
                        child: _PhotoSticker(
                          item: region.coverItems[i],
                          label: region.name,
                          tiltRight: i.isOdd,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _dateLabel(DateTime d) =>
      '${d.year}.${d.month.toString().padLeft(2, '0')}';

  String _fmt(int n) => n.toString().replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (m) => '${m[1]},',
  );
}

class _Node extends StatelessWidget {
  const _Node({required this.color, required this.ring});
  final Color color;
  final Color ring;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 15,
      height: 15,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: ring, width: 3),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.5),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
    );
  }
}

/// 照片贴纸：白边 + 微倾斜，像拍立得
class _PhotoSticker extends StatelessWidget {
  const _PhotoSticker({
    required this.item,
    required this.label,
    required this.tiltRight,
  });

  final MediaItem item;
  final String label;
  final bool tiltRight;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () =>
          openMediaViewer(context, item, heroTag: 'footprint-${item.id}'),
      child: Transform.rotate(
        angle: tiltRight ? 0.045 : -0.06,
        child: Transform.translate(
          offset: Offset(0, tiltRight ? 6 : 0),
          child: Container(
            width: 96,
            height: 112,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: context.c.shadow.withValues(alpha: 0.4),
                  blurRadius: 22,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaThumb(item: item, size: DeviceProfile.thumbCover),
                  Positioned(
                    left: 7,
                    bottom: 7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.42),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 等距地标插画 —— 用 CustomPainter 手绘，不用 emoji/纯色块
class _Landmark extends StatelessWidget {
  const _Landmark({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    // 塔形城市画塔，其余画传统屋顶，视觉上有区分
    final isTower = const {
      '广州',
      '上海',
      '深圳',
      '东京',
      '纽约',
      '巴黎',
      '伦敦',
    }.contains(name);
    return SizedBox(
      width: 150,
      height: 134,
      child: CustomPaint(painter: _LandmarkPainter(isTower: isTower)),
    );
  }
}

class _LandmarkPainter extends CustomPainter {
  _LandmarkPainter({required this.isTower});
  final bool isTower;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.55;
    final baseY = size.height * 0.86;

    // 草地椭圆
    final grassRect = Rect.fromCenter(
      center: Offset(cx, baseY),
      width: 116,
      height: 40,
    );
    canvas.drawOval(
      grassRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFB4E4AE), Color(0xFF6FBE7C)],
        ).createShader(grassRect),
    );

    if (isTower) {
      final p = Path()
        ..moveTo(cx - 14, baseY - 6)
        ..quadraticBezierTo(cx - 26, baseY - 52, cx - 6, baseY - 82)
        ..lineTo(cx + 6, baseY - 82)
        ..quadraticBezierTo(cx + 26, baseY - 52, cx + 14, baseY - 6)
        ..close();
      canvas.drawPath(
        p,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xFFE8F5FF), Color(0xFFFFFFFF), Color(0xFFC6DCEB)],
          ).createShader(Rect.fromLTWH(cx - 26, baseY - 82, 52, 76)),
      );
      final line = Paint()
        ..color = const Color(0xFF7FC3E8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      for (var i = 0; i < 4; i++) {
        final y = baseY - 18 - i * 16;
        canvas.drawArc(
          Rect.fromCenter(center: Offset(cx, y), width: 26.0 - i, height: 10),
          0,
          3.14,
          false,
          line,
        );
      }
      canvas.drawLine(
        Offset(cx, baseY - 82),
        Offset(cx, baseY - 100),
        line..strokeWidth = 1.6,
      );
    } else {
      final blue = Paint()..color = const Color(0xFF3E6DA6);
      final red = Paint()..color = const Color(0xFFBE5340);
      final wall = Paint()..color = const Color(0xFFEFE8D8);

      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, baseY - 4), width: 84, height: 28),
        wall,
      );
      canvas.drawRect(Rect.fromLTWH(cx - 22, baseY - 46, 44, 42), wall);

      for (var i = 0; i < 3; i++) {
        final w = 62.0 - i * 12;
        final y = baseY - 46 - i * 14;
        final p = Path()
          ..moveTo(cx - w / 2, y)
          ..quadraticBezierTo(cx, y - 18, cx + w / 2, y)
          ..lineTo(cx + w / 2, y)
          ..close();
        canvas.drawPath(p, i.isEven ? blue : red);
      }
      canvas.drawCircle(
        Offset(cx, baseY - 92),
        3.5,
        Paint()..color = const Color(0xFFEFC24C),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LandmarkPainter old) => old.isTower != isTower;
}

class _DashPainter extends CustomPainter {
  _DashPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    var y = 0.0;
    while (y < size.height) {
      canvas.drawLine(Offset(1, y), Offset(1, y + 7), paint);
      y += 15;
    }
  }

  @override
  bool shouldRepaint(covariant _DashPainter old) => old.color != color;
}
