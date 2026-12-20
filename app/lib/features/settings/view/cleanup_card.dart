import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../widgets/glass.dart';

class CleanupCard extends StatefulWidget {
  const CleanupCard({super.key, required this.stats});
  final CleanupStats stats;

  @override
  State<CleanupCard> createState() => _CleanupCardState();
}

class _CleanupCardState extends State<CleanupCard> {
  late final _storage = const MethodChannel('cn.fanpian/round')
      .invokeMapMethod<String, int>('storage');
  final _now = DateTime.now();
  int? _selected;

  static DateTime _date(int day) => DateTime.fromMillisecondsSinceEpoch(
    day * Duration.millisecondsPerDay,
    isUtc: true,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final stats = widget.stats;
    final today = CleanupStats.day(_now);
    final first = CleanupStats.firstDay(_now);
    final selected = _selected;
    final active = stats.days.keys
        .where((d) => d >= first && d <= today)
        .length;
    final caption = selected == null
        ? '近 ${CleanupStats.weeks} 周 · 清理了 $active 天'
        : '${_date(selected).month} 月 ${_date(selected).day} 日 · ${stats.days[selected] ?? 0} 项';
    final small = TextStyle(
      fontSize: 12,
      color: c.ink3,
      fontWeight: FontWeight.w500,
    );
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('累计已清理', style: AppText.sub(c)),
              const Spacer(),
              Icon(Icons.auto_awesome_rounded, color: c.accentDeep, size: 18),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '${stats.total}',
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 52,
                    height: 1.12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.6,
                  ),
                ),
                const SizedBox(width: 9),
                Text('项', style: TextStyle(color: c.ink2, fontSize: 16)),
                if (stats.measured > 0 || stats.total == 0)
                  Text(
                    '  ·  约释放 ${stats.bytes == 0 ? "0 MB" : formatBytes(stats.bytes)}',
                    style: TextStyle(
                      color: c.accentDeep,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
          if (stats.measured < stats.total)
            Text('旧版仅保留总数，空间只计已知大小的文件', style: small),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 4,
              spacing: 10,
              children: [
                Text(caption, style: small.copyWith(color: c.ink2)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('少 ', style: small),
                    for (final n in [0, 1, 5, 20])
                      Container(
                        width: 10,
                        height: 10,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                          color: _Calendar.color(c, n),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    Text(' 多', style: small),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          RepaintBoundary(
            child: LayoutBuilder(
              builder: (context, box) {
                const weeks = CleanupStats.weeks;
                final step = box.maxWidth / weeks;
                return Column(
                  children: [
                    Semantics(
                      label: '每日清理记录，$caption',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (details) {
                          final p = details.localPosition;
                          final day =
                              first +
                              (p.dx / step).floor() * 7 +
                              (p.dy / step).floor();
                          setState(
                            () => _selected = day > today || day == _selected
                                ? null
                                : day,
                          );
                        },
                        child: CustomPaint(
                          size: Size(box.maxWidth, step * 7),
                          painter: _Calendar(c, stats, first, today, selected),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 22,
                      child: Stack(
                        children: [
                          for (var i = 0; i < weeks - 1; i++)
                            if (_date(first + i * 7).day <= 7)
                              Positioned(
                                left: step * i,
                                child: Text(
                                  '${_date(first + i * 7).month}月',
                                  style: small,
                                ),
                              ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          FutureBuilder(
            future: _storage,
            builder: (context, snapshot) {
              final total = snapshot.data?['total'] ?? 0;
              final available = snapshot.data?['available'] ?? -1;
              if (total <= 0 || available < 0 || available > total) {
                return const SizedBox.shrink();
              }
              final used = 1 - available / total;
              String gb(int n) => '${(n / 1e9).toStringAsFixed(1)} GB';
              return Column(
                children: [
                  Divider(height: 26, color: c.glassLine),
                  Row(
                    children: [
                      Icon(
                        Icons.phone_android_rounded,
                        color: c.ink2,
                        size: 16,
                      ),
                      const SizedBox(width: 6),
                      Text('手机存储', style: AppText.sub(c)),
                      const Spacer(),
                      Text(
                        '可用 ${gb(available)}',
                        style: small.copyWith(color: c.ink2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: used,
                    minHeight: 7,
                    color: c.accent,
                    backgroundColor: c.paper2,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  const SizedBox(height: 7),
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          '已用 ${gb(total - available)} · ${(used * 100).round()}%',
                          style: small,
                        ),
                        Text('共 ${gb(total)}', style: small),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Calendar extends CustomPainter {
  _Calendar(this.c, this.stats, this.first, this.today, this.selected);
  final AppColors c;
  final CleanupStats stats;
  final int first, today;
  final int? selected;

  static Color color(AppColors c, int count) => count == 0
      ? Color.lerp(c.glass, c.ink, .075)!
      : count < 5
      ? Color.lerp(c.glass, c.accent, .55)!
      : count < 20
      ? c.accent
      : Color.lerp(c.accent, c.ink, .32)!;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / CleanupStats.weeks;
    final paint = Paint();
    for (int day = first; day <= today; day++) {
      final i = day - first;
      final box = Rect.fromLTWH(
        (i ~/ 7) * step,
        (i % 7) * step,
        step,
        step,
      ).deflate(step * .09);
      final tile = RRect.fromRectAndRadius(box, Radius.circular(step * .19));
      canvas.drawRRect(
        tile,
        paint
          ..style = PaintingStyle.fill
          ..color = color(c, stats.days[day] ?? 0),
      );
      if (day == (selected ?? today)) {
        canvas.drawRRect(
          tile,
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = c.accentDeep,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Calendar old) =>
      old.c != c ||
      old.selected != selected ||
      old.stats != stats ||
      old.today != today;
}
