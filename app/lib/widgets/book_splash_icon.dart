import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// 翻篇图标：封面 + 可翻动的书页。图标本身是矢量分层，便于启动动画。
class BookSplashIcon extends StatelessWidget {
  const BookSplashIcon({super.key, this.pageTurn = 0, this.starPulse = 0});

  /// 0 = 书页平放，1 = 书页翻到左侧并淡出。
  final double pageTurn;

  /// 星星的轻微闪烁强度。
  final double starPulse;

  static const _cover = 'assets/icon/book_cover.svg';
  static const _star = 'assets/icon/book_star.svg';
  static const _pageFront = 'assets/icon/book_page_front.svg';
  static const _pageBack = 'assets/icon/book_page_back.svg';

  @override
  Widget build(BuildContext context) {
    final angle = -math.pi * .56 * pageTurn;
    final pageVisible = pageTurn < .892;
    final pageOpacity = pageTurn < .75
        ? 1.0
        : (1 - (pageTurn - .75) / .25).clamp(0.0, 1.0);
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, .0012)
      ..rotateY(angle);

    return Stack(
      fit: StackFit.expand,
      children: [
        SvgPicture.asset(_cover, fit: BoxFit.contain),
        Transform.scale(
          scale: 1 + .22 * starPulse,
          alignment: const Alignment(.3, -.32),
          child: Opacity(
            opacity: (1 - .25 * starPulse).clamp(0.0, 1.0),
            child: SvgPicture.asset(_star, fit: BoxFit.contain),
          ),
        ),
        ClipPath(
          clipper: const _BookFrameClipper(),
          child: Transform(
            alignment: const Alignment(-.28, 0),
            transform: matrix,
            child: Opacity(
              opacity: pageOpacity,
              child: SvgPicture.asset(
                pageVisible ? _pageFront : _pageBack,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 裁切到白色书框内部，翻页时书页不会飞出封面。
class _BookFrameClipper extends CustomClipper<Path> {
  const _BookFrameClipper();

  @override
  Path getClip(Size size) {
    final rect = Rect.fromLTWH(
      size.width * .3025,
      size.height * .3025,
      size.width * .395,
      size.height * .395,
    );
    return Path()..addRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(size.width * .065)),
    );
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}
