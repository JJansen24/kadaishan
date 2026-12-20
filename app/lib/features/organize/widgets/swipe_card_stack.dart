import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../core/device_profile.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/motion_badge.dart';

enum SwipeDecision { delete, keep, favorite }

/// 参考 photoo SwipeIntentResolver。回拉优先，快速甩动也需要最小行程。
SwipeDecision? resolveSwipe(
  Offset travel,
  Offset velocity,
  Size size, {
  bool rightFavorite = false,
}) {
  final threshold = (size.shortestSide * .22).clamp(80.0, 130.0);
  bool passes(double distance, double speed, double limit) =>
      speed >= -150 && (distance > limit || (distance > 28 && speed > 450));
  final horizontal = passes(
    travel.dx.abs(),
    velocity.dx * travel.dx.sign,
    threshold,
  );
  final up = passes(-travel.dy, -velocity.dy, threshold * .88);
  if (up && (!horizontal || -travel.dy > travel.dx.abs())) {
    return rightFavorite ? SwipeDecision.keep : SwipeDecision.favorite;
  }
  if (!horizontal) return null;
  if (travel.dx < 0) return SwipeDecision.delete;
  return rightFavorite ? SwipeDecision.favorite : SwipeDecision.keep;
}

class SwipeCardStack extends StatefulWidget {
  const SwipeCardStack({
    super.key,
    required this.onDecision,
    this.current,
    this.next1,
    this.next2,
    this.onTapCard,
    this.rightFavorite = false,
    this.index = 0,
    this.total = 1,
  });
  final ValueChanged<SwipeDecision> onDecision;
  final MediaItem? current;
  final MediaItem? next1;
  final MediaItem? next2;
  final VoidCallback? onTapCard;
  final bool rightFavorite;
  final int index, total;

  @override
  State<SwipeCardStack> createState() => SwipeCardStackState();
}

class SwipeCardStackState extends State<SwipeCardStack>
    with SingleTickerProviderStateMixin {
  final _drag = ValueNotifier(Offset.zero);
  late final AnimationController _ctrl = AnimationController(vsync: this)
    ..addListener(_tick);
  Offset _from = Offset.zero, _to = Offset.zero;
  bool get busy => _ctrl.isAnimating;

  void _tick() {
    final t = Curves.easeOutCubic.transform(_ctrl.value);
    _drag.value = Offset.lerp(_from, _to, t)!;
  }

  @override
  void didUpdateWidget(SwipeCardStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current != oldWidget.current) {
      cancelMotion();
    }
  }

  void cancelMotion() {
    _ctrl.stop();
    _drag.value = Offset.zero;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _drag.dispose();
    super.dispose();
  }

  Future<void> trigger(SwipeDecision? decision) async {
    if (busy || widget.current == null) return;
    if (decision == null && _drag.value == Offset.zero) return;
    _from = _drag.value;
    _to = switch (decision) {
      null => Offset.zero,
      SwipeDecision.delete => Offset(-context.sw * 1.25, _from.dy),
      _ =>
        (decision == SwipeDecision.favorite) == widget.rightFavorite
            ? Offset(context.sw * 1.25, _from.dy)
            : Offset(_from.dx, -context.sh),
    };
    _ctrl.duration = decision == null
        ? AppDuration.overlay
        : AppDuration.cardFly;
    try {
      await _ctrl.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    _drag.value = Offset.zero;
    if (decision != null) widget.onDecision(decision);
  }

  @override
  Widget build(BuildContext context) {
    final front = widget.current;
    if (front == null) return const SizedBox.shrink();
    final c = context.c;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final radius = BorderRadius.circular(AppRadius.card);
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            if (widget.next2 != null)
              Positioned(
                left: 24,
                right: 24,
                top: 16,
                bottom: 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.accent.withValues(alpha: .4),
                    borderRadius: radius,
                  ),
                ),
              ),
            if (widget.next1 != null)
              Positioned(
                left: 12,
                right: 12,
                top: 8,
                bottom: 7,
                child: RepaintBoundary(
                  child: ClipRRect(
                    borderRadius: radius,
                    child: MediaThumb(
                      item: widget.next1!,
                      size: DeviceProfile.cardThumb(context.sw),
                      showVideoBadge: false,
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              bottom: 14,
              child: GestureDetector(
                onTap: () {
                  if (!busy) widget.onTapCard?.call();
                },
                onPanUpdate: (d) {
                  if (!busy) _drag.value += d.delta;
                },
                onPanCancel: () => trigger(null),
                onPanEnd: (d) => trigger(
                  resolveSwipe(
                    _drag.value,
                    d.velocity.pixelsPerSecond,
                    size,
                    rightFavorite: widget.rightFavorite,
                  ),
                ),
                child: ValueListenableBuilder(
                  valueListenable: _drag,
                  child: RepaintBoundary(
                    child: _Photo(
                      item: front,
                      index: widget.index,
                      total: widget.total,
                    ),
                  ),
                  builder: (context, offset, photo) {
                    final up = -offset.dy > offset.dx.abs();
                    final distance = up ? -offset.dy : offset.dx.abs();
                    final deleting = !up && offset.dx < 0;
                    final favorite = !deleting && up != widget.rightFavorite;
                    return Transform.translate(
                      offset: offset,
                      child: Transform.rotate(
                        angle: (offset.dx / size.width).clamp(-1.0, 1.0) * .14,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            photo!,
                            if (distance > 8)
                              Positioned(
                                top: 60,
                                left: deleting ? 18 : null,
                                right: deleting ? null : 18,
                                child: Opacity(
                                  opacity: (distance / 80).clamp(0.0, 1.0),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      color: deleting ? c.danger : c.accent,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      deleting
                                          ? '待删'
                                          : favorite
                                          ? '收藏'
                                          : '保留',
                                      style: TextStyle(
                                        fontSize: 19,
                                        fontWeight: FontWeight.w800,
                                        color: deleting
                                            ? Colors.white
                                            : c.accentText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.item, required this.index, required this.total});
  final int index, total;
  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final date = item.createdAt;
    final time =
        '${date.hour.toString().padLeft(2, "0")}:${date.minute.toString().padLeft(2, "0")}';
    final day = '${date.year} 年 ${date.month} 月 ${date.day} 日';
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: MotionPhotoView(
        item: item,
        child: MediaThumb(
          item: item,
          size: DeviceProfile.cardThumb(context.sw),
          showVideoBadge: false,
          heroTag: item.id,
        ),
        builder: (photo, badge) => Stack(
          fit: StackFit.expand,
          children: [
            photo,
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, .23, .62, 1],
                    colors: [
                      Color(0x6600120D),
                      Colors.transparent,
                      Colors.transparent,
                      Color(0xCA071512),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 14,
              left: 21,
              right: 21,
              child: Row(
                children: [
                  for (var i = 0; i < (total > 16 ? 1 : total); i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1.5),
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          borderRadius: BorderRadius.circular(3),
                          backgroundColor: Colors.white38,
                          color: Colors.white,
                          value: total > 16
                              ? (index + 1) / total
                              : (i <= index ? 1 : 0),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Positioned(
              top: 28,
              right: 16,
              child: _Pill(text: '${index + 1} / $total'),
            ),
            if (!item.isVideo) Positioned(left: 16, top: 26, child: badge),
            if (item.isVideo) ...[
              Positioned(
                left: 16,
                top: 28,
                child: _Pill(
                  text: mediaDuration(item.durationMs),
                  icon: Icons.videocam_rounded,
                ),
              ),
              const Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0x77001410),
                    shape: BoxShape.circle,
                    border: Border.fromBorderSide(
                      BorderSide(color: Colors.white54),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(9),
                    child: Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 44,
                    ),
                  ),
                ),
              ),
            ],
            Positioned(
              left: 18,
              right: 18,
              bottom: 18,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          day,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 20,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '周${"一二三四五六日"[date.weekday - 1]}  $time   ·   ${item.width} × ${item.height}${(item.sizeBytes ?? 0) > 0 ? '   ·   ${formatBytes(item.sizeBytes!)}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontFeatures: AppText.tnum,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    item.isVideo
                        ? Icons.videocam_outlined
                        : Icons.open_in_full_rounded,
                    color: Colors.white,
                    size: 21,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0x77000D0B),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, color: Colors.white, size: 16),
          const SizedBox(width: 5),
        ],
        Text(
          text,
          style: const TextStyle(
            fontFeatures: AppText.tnum,
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}
