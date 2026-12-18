import 'package:material_ui/material_ui.dart';

import '../core/theme/app_colors.dart';
import '../core/theme/app_theme.dart';

class GlassTabBar extends StatelessWidget {
  const GlassTabBar({super.key, required this.index, required this.onChanged});
  final int index;
  final ValueChanged<int> onChanged;

  static const items = [
    (Icons.style_outlined, Icons.style_rounded, '整理'),
    (Icons.photo_library_outlined, Icons.photo_library_rounded, '相似'),
    (Icons.explore_outlined, Icons.explore_rounded, '足迹'),
    (Icons.grid_view_outlined, Icons.grid_view_rounded, '相簿'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.pageH, 4, AppSpace.pageH, 10),
      child: Material(
        color: context.isDark ? c.glass : c.ink,
        borderRadius: BorderRadius.circular(AppRadius.tabbar),
        child: SizedBox(
          height: 66,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: Semantics(
                    selected: i == index,
                    button: true,
                    child: InkWell(
                      onTap: () => onChanged(i),
                      borderRadius: BorderRadius.circular(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            i == index ? items[i].$2 : items[i].$1,
                            color: i == index ? c.accent : Colors.white70,
                            size: 23,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            items[i].$3,
                            style: TextStyle(
                              height: 1.15,
                              fontSize: 11,
                              color: i == index ? c.accent : Colors.white70,
                              fontWeight: i == index
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
