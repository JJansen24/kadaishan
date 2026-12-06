import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';

/// 旅程轴 —— 左侧虚线 + 品牌色节点，每站含地区名/统计/地标/照片卡
/// 整页连续滚动，末尾内容会被底部玻璃栏半遮（刻意，暗示可继续）
class JourneyTimeline extends StatelessWidget {
  const JourneyTimeline({super.key});

  static const _regions = <_Region>[
    _Region(
      index: '01 · 最近',
      name: '广东',
      photos: 2544,
      videos: 207,
      shots: [('清远', true), ('广州', false)],
    ),
    _Region(
      index: '02',
      name: '北京',
      photos: 715,
      videos: 21,
      shots: [('东城', false), ('海淀', false)],
    ),
    _Region(
      index: '03',
      name: '广西',
      photos: 518,
      videos: 59,
      shots: [('桂林', false), ('阳朔', false)],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(left: AppSpace.pageH, right: AppSpace.pageH, bottom: 20),
      child: Stack(
        children: [
          // 左侧虚线
          Positioned(
            left: 6.5,
            top: 14,
            bottom: 40,
            child: CustomPaint(
              size: const Size(2, double.infinity),
              painter: _DashPainter(color: context.c.ink3.withValues(alpha: 0.5)),
            ),
          ),
          Column(
            children: [
              for (final r in _regions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 22),
                  child: _RegionBlock(region: r),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Region {
  const _Region({
    required this.index,
    required this.name,
    required this.photos,
    required this.videos,
    required this.shots,
  });
  final String index;
  final String name;
  final int photos;
  final int videos;
  final List<(String, bool)> shots;
}

class _RegionBlock extends StatelessWidget {
  const _RegionBlock({required this.region});
  final _Region region;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(left: 34),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 节点 + 地标（右上角）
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
                region.index,
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: c.ink3),
              ),
              const SizedBox(height: 6),
              Text(region.name, style: AppText.region(c)),
              const SizedBox(height: 8),
              RichText(
                text: TextSpan(
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.ink),
                  children: [
                    TextSpan(text: _fmt(region.photos) + ' 张照片'),
                    TextSpan(text: '  ·  ', style: TextStyle(color: c.ink3)),
                    TextSpan(text: '${region.videos} 个视频'),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 118,
                child: Row(
                  children: [
                    for (var i = 0; i < region.shots.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 9),
                        child: _PhotoSticker(
                          label: region.shots[i].$1,
                          play: region.shots[i].$2,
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
}

String _fmt(int n) => n.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );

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
          BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
    );
  }
}

/// 照片贴纸：白边 + 微倾斜，像拍立得
class _PhotoSticker extends StatelessWidget {
  const _PhotoSticker({required this.label, required this.play, required this.tiltRight});
  final String label;
  final bool play;
  final bool tiltRight;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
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
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(-0.4, -1),
                      end: Alignment(0.3, 1),
                      colors: [Color(0xFFF6C48C), Color(0xFFD98A63), Color(0xFF7B5470)],
                    ),
                  ),
                ),
                if (play)
                  const Center(
                    child: Icon(Icons.play_arrow_rounded, size: 32, color: Colors.white70),
                  ),
                Positioned(
                  left: 7,
                  bottom: 7,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      label,
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white),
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

/// 等距地标插画占位（真实实现换成 SVG 资源）
class _Landmark extends StatelessWidget {
  const _Landmark({required this.name});
  final String name;

  @override
  Widget build(BuildContext context) {
    final isGz = name == '广东';
    return SizedBox(
      width: 150,
      height: 134,
      child: CustomPaint(painter: _LandmarkPainter(isTower: isGz)),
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
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, baseY), width: 116, height: 40),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFB4E4AE), Color(0xFF6FBE7C)],
        ).createShader(Rect.fromCenter(center: Offset(cx, baseY), width: 116, height: 40)),
    );

    if (isTower) {
      // 广州塔：细长收腰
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
      // 光带
      final line = Paint()
        ..color = const Color(0xFF7FC3E8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      for (var i = 0; i < 4; i++) {
        final y = baseY - 18 - i * 16;
        canvas.drawArc(Rect.fromCenter(center: Offset(cx, y), width: 26.0 - i, height: 10), 0, 3.14, false, line);
      }
      canvas.drawLine(Offset(cx, baseY - 82), Offset(cx, baseY - 100), line..strokeWidth = 1.6);
    } else {
      // 天坛：三层伞顶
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
        canvas.drawPath(p, (i.isEven ? blue : red));
      }
      canvas.drawCircle(Offset(cx, baseY - 92), 3.5, Paint()..color = const Color(0xFFEFC24C));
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
    double y = 0;
    while (y < size.height) {
      canvas.drawLine(Offset(1, y), Offset(1, y + 7), paint);
      y += 15;
    }
  }

  @override
  bool shouldRepaint(covariant _DashPainter old) => old.color != color;
}
