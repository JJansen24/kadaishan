import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 使用图标原有的折角、星芒和配色。画布留出左侧空间供封面越过书脊。
class BookSplashIcon extends StatelessWidget {
  const BookSplashIcon({super.key, this.pageTurn = 0, this.starPulse = 0});
  final double pageTurn;
  final double starPulse;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _BookPainter(pageTurn, starPulse),
    size: const Size.square(300),
  );
}

class _BookPainter extends CustomPainter {
  const _BookPainter(this.t, this.pulse);
  final double t, pulse;
  static const _green = Color(0xff0b8964);
  static const _paper = Color(0xfffafffc);
  static const _ink = Color(0xff074535);

  double _phase(double start, double end) =>
      Interval(start, end, curve: Curves.easeInOutCubic).transform(t);

  Paint _gradient(Rect rect, List<Color> colors, {bool vertical = false}) =>
      Paint()
        ..shader = LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          colors: colors,
        ).createShader(rect);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 300;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    final grow = _phase(0, .62);
    final open = _phase(.13, .86);
    final unfold = math.max(_phase(.31, .82), -math.cos(open * math.pi));
    final spine = -17.5 * (1 - grow);
    final width = 31 + 78 * grow;
    final height = 35 + 96 * grow;
    final top = -15 - 50 * grow;
    final radius = 30 - 21 * grow;
    final right = spine + width + 6 * (1 - grow);
    final left = spine - width * unfold;
    final bound = Rect.lerp(
      const Rect.fromLTWH(-60, -60, 120, 120),
      Rect.fromLTRB(left - 7, top - 6, right + 7, top + height + 9),
      grow,
    )!;
    final cover = RRect.fromRectAndRadius(bound, Radius.circular(radius));
    if (grow > 0) {
      canvas.drawShadow(
        Path()..addRRect(cover),
        _ink.withValues(alpha: .38 * grow),
        10 * grow,
        false,
      );
    }
    canvas.drawRRect(
      cover,
      _gradient(bound, const [
        Color(0xff50c292),
        Color(0xff34916c),
        Color(0xff1a6145),
      ], vertical: true),
    );

    final rim = 1 - _phase(.05, .40);
    if (rim > 0) {
      final frame = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset.zero,
          width: 58 + 24 * grow,
          height: 58 + 28 * grow,
        ),
        const Radius.circular(12),
      );
      canvas.drawRRect(
        frame,
        _gradient(frame.outerRect, [
          const Color(0xff0ab27b).withValues(alpha: rim),
          _green.withValues(alpha: rim),
        ], vertical: true),
      );
      canvas.drawRRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = const Color(0xffe9efef).withValues(alpha: rim),
      );
    }
    canvas.save();
    canvas.translate(spine, top);
    // 每一层独立绕书脊旋转。外缘的高度随离开纸面的距离变化。
    final rect = Rect.fromLTWH(0, 0, width, height);
    final base = RRect.fromRectAndRadius(rect, Radius.circular(3 + grow * 2));
    canvas.drawRRect(
      base.shift(Offset(4 - 2 * grow, 3 + 2 * grow)),
      Paint()..color = const Color(0xff98e3c2),
    );
    canvas.drawRRect(
      base.shift(Offset(2 - 2 * grow, 2 + grow)),
      Paint()..color = const Color(0xffdaf3e7),
    );

    void leaf(double turn, {bool front = false, bool inside = false}) {
      final angle = math.pi * turn;
      final lift = math.sin(angle);
      final dx = width * math.cos(angle);
      final curl = 10 * grow + 12 * lift;
      final skew = front ? -5 * (1 - grow) : 0.0;
      final edgeY = skew - 11 * lift * grow;
      final edgeBottom = height + skew + 8 * lift * grow;
      final radius = math.min(dx.abs() * .2, 4.0);
      final sign = dx.sign;
      final path = Path()
        ..moveTo(0, 3 * grow)
        ..quadraticBezierTo(
          dx * .45,
          -curl + skew * .5,
          dx - sign * radius,
          edgeY,
        )
        ..quadraticBezierTo(dx, edgeY, dx, edgeY + radius)
        ..quadraticBezierTo(
          dx - 5 * lift * grow,
          height * .48,
          dx,
          edgeBottom - radius,
        )
        ..quadraticBezierTo(dx, edgeBottom, dx - sign * radius, edgeBottom)
        ..quadraticBezierTo(
          dx * .44,
          height - curl + skew * .5,
          0,
          height + 3 * grow,
        )
        ..close();
      final area = path.getBounds();
      final shade = Color.lerp(
        const Color(0xffcceadd),
        const Color(0xff79b8a0),
        lift,
      )!;
      final light = Color.lerp(_paper, const Color(0xffd0ebe0), lift)!;
      if (lift > .01) {
        canvas.drawShadow(
          path,
          _ink.withValues(alpha: .42),
          2 + 7 * lift,
          false,
        );
      }
      canvas.drawPath(
        path,
        _gradient(
          area,
          dx >= 0
              ? [shade, light, const Color(0xffedf9f1)]
              : [const Color(0xffe8f6ee), light, shade],
        ),
      );
      canvas.save();
      canvas.clipPath(path);
      if (inside) {
        _landscape(canvas, rect, _phase(.29, .65));
      }
      if (front && dx > 0) {
        // 原图标翘起的右下角，随封面一起收拢。
        final fold = 1 - _phase(.22, .5);
        if (fold > 0) {
          canvas.drawRect(
            area,
            Paint()..color = const Color(0xffe8eced).withValues(alpha: fold),
          );
          final corner = Path()
            ..moveTo(dx, height * .25)
            ..quadraticBezierTo(dx * .98, height * .56, dx * .62, height * .58)
            ..quadraticBezierTo(dx * .54, height * .94, dx * .31, height)
            ..lineTo(dx, height)
            ..close();
          canvas.drawShadow(
            corner,
            _ink.withValues(alpha: .35 * fold),
            3,
            false,
          );
          canvas.drawPath(
            corner,
            _gradient(area, [
              const Color(0xfff1fff9).withValues(alpha: fold),
              const Color(0xff95dfb8).withValues(alpha: fold),
            ]),
          );
        }
      }
      if (turn > .5 && dx < -15) {
        // 扉页的细线随透视一起展开。
        final pen = Paint()
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..color = _green.withValues(alpha: .17 * turn);
        for (var row = 0; row < 3; row++) {
          final y = height * (.42 + row * .08);
          canvas.drawLine(
            Offset(dx * .76, y),
            Offset(dx * (row == 2 ? .45 : .24), y - 2),
            pen,
          );
        }
      }
      canvas.restore();
    }

    leaf(0, inside: true);
    if (unfold > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-width * unfold - 2, 4, 0, height + 5),
          const Radius.circular(5),
        ),
        Paint()..color = const Color(0xffaad9c6),
      );
    }
    // 后翻的纸在过书脊之前压在下面，越过后成为左页最上层。
    final turns = [open, _phase(.25, .94), _phase(.37, 1)];
    for (var i = 0; i < turns.length; i++) {
      if (turns[i] >= .5) leaf(turns[i], front: i == 0);
    }
    for (var i = turns.length - 1; i >= 0; i--) {
      if (turns[i] < .5) leaf(turns[i], front: i == 0);
    }
    canvas.restore();

    final sparkle = Offset(19 + 111 * grow, -20 - 61 * grow);
    canvas.translate(sparkle.dx, sparkle.dy);
    canvas.rotate(.32 * pulse);
    canvas.scale(1 + 1.55 * pulse);
    final star = Path()
      ..moveTo(0, -3.2)
      ..quadraticBezierTo(.6, -.6, 3.2, 0)
      ..quadraticBezierTo(.6, .6, 0, 3.2)
      ..quadraticBezierTo(-.6, .6, -3.2, 0)
      ..quadraticBezierTo(-.6, -.6, 0, -3.2);
    canvas.drawPath(
      star,
      Paint()..color = Color.lerp(Colors.white, const Color(0xff45c998), grow)!,
    );
  }

  void _landscape(Canvas canvas, Rect page, double opacity) {
    if (opacity <= 0) return;
    canvas.save();
    canvas.translate(page.width * .13, page.height * .17);
    canvas.scale(page.width * .0075);
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 100, 82),
        const Radius.circular(6),
      ),
    );
    canvas.drawColor(
      const Color(0xffd2f1e8).withValues(alpha: opacity),
      BlendMode.srcOver,
    );
    canvas.drawCircle(
      const Offset(70, 24),
      10,
      Paint()..color = const Color(0xffffbd72).withValues(alpha: opacity),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 63)
        ..lineTo(34, 28)
        ..lineTo(91, 82)
        ..lineTo(0, 82)
        ..close(),
      Paint()..color = const Color(0xff78cfac).withValues(alpha: opacity),
    );
    canvas.drawPath(
      Path()
        ..moveTo(14, 82)
        ..lineTo(78, 42)
        ..lineTo(100, 58)
        ..lineTo(100, 82)
        ..close(),
      Paint()..color = _green.withValues(alpha: opacity),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BookPainter old) => t != old.t || pulse != old.pulse;
}
