import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../widgets/press_feedback.dart';

import '../../../core/theme/app_motion.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass.dart';
import '../../../data/models/media_item.dart';

/// 完成战报 —— 一轮整理结束后的结果页
class ReportView extends StatelessWidget {
  const ReportView({
    super.key,
    required this.total,
    required this.deleted,
    required this.favorites,
    required this.approxMb,
    required this.duration,
    required this.onNextRound,
    this.onUndo,
    required this.onViewTrash,
  });

  final int total;
  final int deleted;
  final int favorites;
  final double approxMb;
  final Duration duration;
  final VoidCallback onNextRound;
  final VoidCallback? onUndo;
  final VoidCallback onViewTrash;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final kept = total - deleted;
    final space = formatBytes((approxMb * (1 << 20)).round()).split(' ');

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : AppMotion.panelIn,
      curve: AppMotion.arrive,
      builder: (_, t, child) => Transform.translate(
        offset: Offset(0, 14 * (1 - t)),
        child: Opacity(opacity: t, child: child),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
        child: Column(
          children: [
            const SizedBox(height: 34),
            _Ring(
              progress: total == 0 ? 0 : kept / total,
              value: '$total',
              label: '本轮已整理',
            ),
            const SizedBox(height: 30),
            Text(
              deleted == 0 ? '这一轮，都留下了' : '这一轮，整理好了',
              style: AppText.h1Small(c),
            ),
            const SizedBox(height: 12),
            Text(
              '已整理 $total 项，保留 $kept 项，其中收藏 $favorites 项',
              style: AppText.sub(c),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 30),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    label: '整理',
                    value: '$total',
                    unit: '项',
                    color: c.ink,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Stat(
                    label: '待删',
                    value: '$deleted',
                    unit: '项',
                    color: c.danger,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _Stat(
                    label: '预计可释放',
                    value: space.first,
                    unit: space.last,
                    color: c.ink,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Stat(
                    label: '用时',
                    value: _fmtDuration(duration),
                    unit: '',
                    color: c.ink,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (onUndo != null)
              TextButton.icon(
                onPressed: onUndo,
                icon: const Icon(Icons.undo_rounded),
                label: const Text('撤销上次操作'),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: PressFeedback(
                scale: .97,
                child: GestureDetector(
                  onTap: onViewTrash,
                  child: Container(
                    height: 58,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      color: c.danger.withValues(alpha: 0.10),
                      border: Border.all(
                        color: c.danger.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: c.danger,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '查看待删箱',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: c.danger,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: PressFeedback(
                scale: .97,
                child: GestureDetector(
                  onTap: onNextRound,
                  child: Container(
                    height: 58,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      color: c.accent,
                    ),
                    child: Center(
                      child: Text(
                        '再来一轮',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: c.accentText,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 30),
          ],
        ),
      ),
    );
  }

  String _fmtDuration(Duration d) {
    if (d.inMinutes > 0) return '${d.inMinutes} 分 ${d.inSeconds % 60} 秒';
    return '${d.inSeconds} 秒';
  }
}

class _Ring extends StatelessWidget {
  const _Ring({
    required this.progress,
    required this.value,
    required this.label,
  });

  final double progress;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: progress.clamp(0.0, 1.0)),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 740),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) {
        return SizedBox(
          width: 200,
          height: 200,
          child: CustomPaint(
            painter: _RingPainter(
              progress: v,
              track: c.ink.withValues(alpha: 0.07),
              start: Color.lerp(c.accent, Colors.white, .15)!,
              end: c.accentDeep,
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: AppText.num(
                      TextStyle(
                        fontSize: 44,
                        fontWeight: FontWeight.w800,
                        color: c.ink,
                        letterSpacing: -2,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      color: c.ink3,
                      letterSpacing: 2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.track,
    required this.start,
    required this.end,
  });

  final double progress;
  final Color track;
  final Color start;
  final Color end;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 8;
    const strokeWidth = 12.0;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // 轨道
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );

    // 进度
    if (progress > 0) {
      final sweep = math.pi * 2 * progress;
      canvas.drawArc(
        rect,
        -math.pi / 2,
        sweep,
        false,
        Paint()
          ..shader = SweepGradient(
            startAngle: -math.pi / 2,
            endAngle: -math.pi / 2 + math.pi * 2,
            colors: [start, end, start],
            transform: GradientRotation(-math.pi / 2),
          ).createShader(rect)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = progress >= 0.999 ? StrokeCap.butt : StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.track != track ||
      old.start != start ||
      old.end != end;
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    required this.unit,
    required this.color,
  });

  final String label;
  final String value;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GlassCard(
      radius: AppRadius.row,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: c.ink3, letterSpacing: 0.8),
          ),
          const SizedBox(height: 7),
          RichText(
            text: TextSpan(
              style: AppText.num(
                TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              children: [
                TextSpan(text: value),
                if (unit.isNotEmpty)
                  TextSpan(
                    text: ' $unit',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: c.ink3,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
