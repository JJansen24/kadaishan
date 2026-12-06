import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass.dart';
import '../widgets/journey_timeline.dart';

/// 足迹 —— 可连续下滑的旅程轴
class FootprintPage extends StatefulWidget {
  const FootprintPage({super.key});

  @override
  State<FootprintPage> createState() => _FootprintPageState();
}

class _FootprintPageState extends State<FootprintPage> {
  bool _mapMode = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        const PageHeader(
          title: '足迹',
          subtitle: '11 个地区 · 4,681 个回忆',
          badge: true,
        ),
        const SizedBox(height: 14),
        // 分段控件独立一行，避免与标题挤压
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _Segmented(
              on: _mapMode,
              onChanged: (v) => setState(() => _mapMode = v),
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Expanded(child: JourneyTimeline()),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return GlassCard(
      radius: 16,
      padding: const EdgeInsets.all(4),
      child: SizedBox(
        height: 38,
        width: 150,
        child: Row(
          children: [
            _seg(context, '足迹', !on, () => onChanged(false)),
            _seg(context, '地图', on, () => onChanged(true)),
          ],
        ),
      ),
    );
  }

  Widget _seg(BuildContext context, String label, bool active, VoidCallback tap) {
    final c = context.c;
    return Expanded(
      child: GestureDetector(
        onTap: tap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: active ? c.ink : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: active ? c.paper : c.ink2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}