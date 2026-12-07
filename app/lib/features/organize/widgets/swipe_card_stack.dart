import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../core/device_profile.dart';
import '../../../widgets/media_thumb.dart';

enum SwipeDecision { delete, keep, favorite }

/// 卡片滑流 —— 全 App 最核心的交互
///
/// 设计要点（来自视觉规范）：
/// - 前卡跟手，位移驱动旋转（±8°）
/// - 位移超过 30% 屏宽才飞出，否则 spring 回弹
/// - 后两张卡只露出底部一条，靠**提亮卡面**而非降透明度
/// - 每次决策触发轻触觉反馈
class SwipeCardStack extends StatefulWidget {
  const SwipeCardStack({
    super.key,
    required this.onDecision,
    this.current,
    this.next1,
    this.next2,
    this.onUndo,
    this.onTapCard,
  });

  final ValueChanged<SwipeDecision> onDecision;
  final MediaItem? current;
  final MediaItem? next1;
  final MediaItem? next2;
  final VoidCallback? onUndo;

  /// 点击当前卡片 —— 打开全屏查看器
  final VoidCallback? onTapCard;

  @override
  State<SwipeCardStack> createState() => SwipeCardStackState();
}

class SwipeCardStackState extends State<SwipeCardStack> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  Offset _drag = Offset.zero;
  bool _flying = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 320));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 外部（底部大按钮）触发同一个飞出动画
  Future<void> trigger(SwipeDecision d) async {
    if (_flying || widget.current == null) return;
    final w = context.sw;
    switch (d) {
      case SwipeDecision.delete:
        await _fly(Offset(-w * 1.4, _drag.dy), d);
      case SwipeDecision.keep:
        await _fly(Offset(w * 1.4, _drag.dy), d);
      case SwipeDecision.favorite:
        await _fly(const Offset(0, -220), d);
    }
  }

  Future<void> _fly(Offset target, SwipeDecision d) async {
    _flying = true;
    final begin = _drag;
    final curve = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);

    void tick() {
      if (!mounted) return;
      setState(() => _drag = Offset.lerp(begin, target, curve.value)!);
    }

    curve.addListener(tick);
    _ctrl.reset();
    await _ctrl.forward();
    curve.removeListener(tick);
    if (!mounted) return;

    _flying = false;
    setState(() => _drag = Offset.zero);
    widget.onDecision(d);
  }

  Future<void> _springBack() async {
    _flying = true;
    final begin = _drag;
    final curve = CurvedAnimation(parent: _ctrl, curve: Curves.elasticOut);

    void tick() {
      if (!mounted) return;
      setState(() => _drag = Offset.lerp(begin, Offset.zero, curve.value)!);
    }

    curve.addListener(tick);
    _ctrl.reset();
    await _ctrl.forward();
    curve.removeListener(tick);
    if (!mounted) return;
    setState(() {
      _drag = Offset.zero;
      _flying = false;
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final w = context.sw;
    final threshold = w * 0.30;
    final vx = d.velocity.pixelsPerSecond.dx;

    if (_drag.dx.abs() > threshold || vx.abs() > 900) {
      final goLeft = _drag.dx < 0 || vx < 0;
      _fly(Offset(goLeft ? -w * 1.4 : w * 1.4, _drag.dy),
          goLeft ? SwipeDecision.delete : SwipeDecision.keep);
    } else if (_drag.dy < -w * 0.22) {
      _fly(const Offset(0, -220), SwipeDecision.favorite);
    } else {
      _springBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = context.sw;
    final rot = (_drag.dx / w) * 0.14; // ≈ ±8°
    final swipeRatio = (_drag.dx / (w * 0.30)).clamp(-1.0, 1.0);
    final favRatio = ((-_drag.dy) / (w * 0.22)).clamp(0.0, 1.0);

    if (widget.current == null) {
      return const SizedBox.shrink();
    }

    return Stack(
      alignment: Alignment.center,
      children: [
        // 第三张
        if (widget.next2 != null)
          Positioned.fill(
            child: Transform.translate(
              offset: const Offset(0, 38),
              child: Transform.scale(
                scale: 0.93,
                child: _CardSurface(item: widget.next2!, back: 2),
              ),
            ),
          ),
        // 第二张
        if (widget.next1 != null)
          Positioned.fill(
            child: Transform.translate(
              offset: const Offset(0, 19),
              child: Transform.scale(
                scale: 0.965,
                child: _CardSurface(item: widget.next1!, back: 1),
              ),
            ),
          ),
        // 前卡
        Positioned.fill(
          child: GestureDetector(
            onTap: widget.onTapCard,
            onPanUpdate: _flying ? null : (d) => setState(() => _drag += d.delta),
            onPanEnd: _flying ? null : _onDragEnd,
            child: Transform.translate(
              offset: _drag,
              child: Transform.rotate(
                angle: rot,
                child: _CardSurface(
                  item: widget.current!,
                  swipeRatio: swipeRatio,
                  favRatio: favRatio,
                  heroTag: widget.current!.id,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CardSurface extends StatelessWidget {
  const _CardSurface({
    required this.item,
    this.back = 0,
    this.swipeRatio = 0,
    this.favRatio = 0,
    this.heroTag,
  });

  final MediaItem item;

  /// 0=前卡 1=第二张 2=第三张
  final int back;
  final double swipeRatio;
  final double favRatio;
  final Object? heroTag;

  String get _dateLabel => '${item.createdAt.month} 月 ${item.createdAt.day} 日';

  String get _timeLabel {
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final wd = weekdays[item.createdAt.weekday - 1];
    final h = item.createdAt.hour.toString().padLeft(2, '0');
    final m = item.createdAt.minute.toString().padLeft(2, '0');
    return '$wd · $h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final isBack = back > 0;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: isBack ? 0.28 : 0.45),
            blurRadius: isBack ? 30 : 54,
            offset: Offset(0, isBack ? 14 : 26),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 后卡：提亮的实体卡面，而非降透明度
            if (isBack)
              ColoredBox(color: back == 1 ? const Color(0xFF34343C) : const Color(0xFF2E2E36))
            else
              MediaThumb(
                item: item,
                size: DeviceProfile.cardThumb(MediaQuery.sizeOf(context).width),
                showVideoBadge: false,
                heroTag: heroTag,
              ),

            if (isBack)
              Opacity(
                opacity: back == 1 ? 0.34 : 0.22,
                child: MediaThumb(
                  item: item,
                  size: DeviceProfile.cardThumbBack(MediaQuery.sizeOf(context).width),
                  showVideoBadge: false,
                ),
              ),

            if (!isBack) ...[
              // 底部压暗保证白字可读
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.22),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.66),
                    ],
                    stops: const [0, 0.45, 1],
                  ),
                ),
              ),
              // 视频角标
              if (item.isVideo)
                Positioned(
                  left: 18,
                  top: 18,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.videocam_rounded, size: 13, color: Colors.white),
                        SizedBox(width: 4),
                        Text('视频', style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              // 底部信息
              Positioned(
                left: 20,
                right: 20,
                bottom: 20,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _dateLabel,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              shadows: [Shadow(blurRadius: 14, color: Colors.black54, offset: Offset(0, 2))],
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _timeLabel,
                            style: const TextStyle(fontSize: 11, color: Colors.white70, letterSpacing: 0.6),
                          ),
                        ],
                      ),
                    ),
                    if (item.width > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.34),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Text(
                          '${item.width}×${item.height}',
                          style: const TextStyle(fontSize: 11, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
              // 印章
              if (swipeRatio < -0.02)
                Positioned(
                  left: 22,
                  top: 44,
                  child: Opacity(
                    opacity: (-swipeRatio).clamp(0.0, 1.0),
                    child: Transform.rotate(
                      angle: -0.24,
                      child: _Stamp(text: '删除', color: c.danger),
                    ),
                  ),
                ),
              if (swipeRatio > 0.02)
                Positioned(
                  right: 22,
                  top: 44,
                  child: Opacity(
                    opacity: swipeRatio.clamp(0.0, 1.0),
                    child: Transform.rotate(
                      angle: 0.24,
                      child: _Stamp(text: '保留', color: c.accent),
                    ),
                  ),
                ),
              if (favRatio > 0.02)
                Positioned.fill(
                  child: Opacity(
                    opacity: favRatio.clamp(0.0, 1.0) * 0.9,
                    child: Center(
                      child: Transform.scale(
                        scale: 0.9 + favRatio * 0.2,
                        child: Icon(Icons.favorite_rounded, size: 84, color: c.accent),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  const _Stamp({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color, width: 3),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 4, color: color),
      ),
    );
  }
}
