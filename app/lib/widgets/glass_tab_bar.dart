import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import 'glass.dart';

/// 底部玻璃导航 —— 4 个 Tab，不含设置
/// 选中态：文字加粗 + 下方品牌色短横线
class GlassTabBar extends StatelessWidget {
  const GlassTabBar({
    super.key,
    required this.index,
    required this.onChanged,
  });

  final int index;
  final ValueChanged<int> onChanged;

  static const items = <({IconData icon, String label})>[
    (icon: Icons.view_agenda_outlined, label: '整理'),
    (icon: Icons.auto_awesome_mosaic_outlined, label: '相似'),
    (icon: Icons.place_outlined, label: '足迹'),
    (icon: Icons.grid_view_rounded, label: '相簿'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Positioned(
      left: 16,
      right: 16,
      bottom: 22,
      child: GlassCard(
        radius: AppRadius.tabbar,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: SizedBox(
          height: 72,
          child: Row(
            children: List.generate(items.length, (i) {
              final on = i == index;
              final it = items[i];
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        it.icon,
                        size: 21,
                        color: on ? c.ink : c.ink2.withValues(alpha: 0.62),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        it.label,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1,
                          letterSpacing: 0.4,
                          fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                          color: on ? c.ink : c.ink2.withValues(alpha: 0.62),
                        ),
                      ),
                      const SizedBox(height: 5),
                      AnimatedContainer(
                        duration: AppDuration.overlay,
                        curve: Curves.easeOut,
                        width: on ? 13 : 0,
                        height: 2.5,
                        decoration: BoxDecoration(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
