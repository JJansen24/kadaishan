import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';

enum SwipeDecision { delete, keep, favorite }

/// 卡片滑流 —— 全 App 最核心的交互
///
/// 设计要点（来自视觉规范）：
/// - 前卡跟手，位移驱动旋转（±8°）
/// - 位移超过 30% 屏宽才飞出，否则 spring 回弹
/// - 后两张卡只露出底部一条，靠**提亮卡面**而非降透明度（深色背景下降透明度会消失）
/// - 每次决策触发轻触觉反馈
class SwipeCardStack extends StatefulWidget {
  const SwipeCardStack({super.key, required this.onDecision});

  final ValueChanged<SwipeDecision> onDecision;

  @override
  State<SwipeCardStack> createState() => _SwipeCardStackState();
}

class _SwipeCardStackState extends State<SwipeCardStack> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  Animation<double> _anim = const AlwaysStoppedAnimation(0);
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

  void _animateTo(Offset target, {required bool fly, SwipeDecision? decision}) {
    _flying = fly;
    final begin = _drag;
    _anim = Tween(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _ctrl,
        curve: fly ? Curves.easeOutCubic : Curves.elasticOut,
      ),
    );
    void tick() {
      setState(() => _drag = Offset.lerp(begin, target, _anim.value)!);
    }

    _ctrl.reset();
    _anim.addListener(tick);
    _ctrl.forward().whenComplete(() {
      _anim.removeListener(tick);
      if (!mounted) return;
      if (fly) {
        HapticFeedback.lightImpact();
        setState(() {
          _drag = Offset.zero;
          _flying = false;
        });
        widget.onDecision(decision!);
      } else {
        setState(() => _flying = false);
      }
    });
  }

  void _onDragEnd(DragEndDetails d) {
    final w = context.sw;
    final threshold = w * 0.30;
    final vx = d.velocity.pixelsPerSecond.dx;

    if (_drag.dx.abs() > threshold || vx.abs() > 900) {
      final goLeft = _drag.dx < 0 || vx < 0;
      _animateTo(
        Offset(goLeft ? -w * 1.4 : w * 1.4, _drag.dy),
        fly: true,
        decision: goLeft ? SwipeDecision.delete : SwipeDecision.keep,
      );
    } else if (_drag.dy < -w * 0.22) {
      _animateTo(const Offset(0, -200), fly: true, decision: SwipeDecision.favorite);
    } else {
      _animateTo(Offset.zero, fly: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = context.sw;
    final rot = (_drag.dx / w) * 0.14; // ≈ ±8°
    final swipeRatio = (_drag.dx / (w * 0.30)).clamp(-1.0, 1.0);
    final favRatio = ((-_drag.dy) / (w * 0.22)).clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 第三张（最底）
          Positioned.fill(
            child: Transform.translate(
              offset: const Offset(0, 38),
              child: Transform.scale(
                scale: 0.93,
                child: const _CardSurface(tone: 2),
              ),
            ),
          ),
          // 第二张
          Positioned.fill(
            child: Transform.translate(
              offset: const Offset(0, 19),
              child: Transform.scale(
                scale: 0.965,
                child: const _CardSurface(tone: 1),
              ),
            ),
          ),
          // 前卡
          Positioned.fill(
            child: GestureDetector(
              onPanUpdate: _flying
                  ? null
                  : (d) => setState(() => _drag += d.delta),
              onPanEnd: _flying ? null : _onDragEnd,
              child: Transform.translate(
                offset: _drag,
                child: Transform.rotate(
                  angle: rot,
                  child: _CardSurface(
                    tone: 0,
                    keepRatio: swipeRatio,
                    favRatio: favRatio,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 卡片本体：渐变照片占位 + 底部信息 + 左右滑动印章
class _CardSurface extends StatelessWidget {
  const _CardSurface({
    required this.tone,
    this.keepRatio = 0,
    this.favRatio = 0,
  });

  /// 0=前卡 1=第二张 2=第三张
  final int tone;
  final double keepRatio;
  final double favRatio;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final isBack = tone > 0;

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
            // 照片占位：暖橙渐变（真实实现换成 AssetEntity 缩略图）
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: const Alignment(-0.4, -1),
                  end: const Alignment(0.3, 1),
                  colors: isBack
                      ? const [Color(0xFF3A3A42), Color(0xFF2A2A31)]
                      : const [Color(0xFFF6C48C), Color(0xFFD98A63), Color(0xFF7B5470), Color(0xFF33243F)],
                  stops: isBack ? null : const [0, 0.4, 0.76, 1],
                ),
              ),
            ),
            if (!isBack) ...[
              // 底部压暗，保证白字可读
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.22),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.62),
                    ],
                    stops: const [0, 0.45, 1],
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
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '5 月 12 日',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              shadows: [Shadow(blurRadius: 14, color: Colors.black54, offset: Offset(0, 2))],
                            ),
                          ),
                          SizedBox(height: 5),
                          Text(
                            '周日 · 18:42',
                            style: TextStyle(fontSize: 11, color: Colors.white70, letterSpacing: 0.6),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.34),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Text(
                        '3.2 MB',
                        style: TextStyle(fontSize: 11, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
              // 左滑：删除印章
              if (keepRatio < -0.02)
                Positioned(
                  left: 22,
                  top: 44,
                  child: Opacity(
                    opacity: (-keepRatio).clamp(0.0, 1.0),
                    child: Transform.rotate(
                      angle: -0.24,
                      child: _Stamp(text: '删除', color: c.danger),
                    ),
                  ),
                ),
              // 右滑：保留印章
              if (keepRatio > 0.02)
                Positioned(
                  right: 22,
                  top: 44,
                  child: Opacity(
                    opacity: keepRatio.clamp(0.0, 1.0),
                    child: Transform.rotate(
                      angle: 0.24,
                      child: _Stamp(text: '保留', color: c.accent),
                    ),
                  ),
                ),
              // 上滑：收藏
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
