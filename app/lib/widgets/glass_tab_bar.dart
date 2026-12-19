import 'package:material_ui/material_ui.dart';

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
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.glassLine)),
      ),
      child: Material(
        color: Colors.transparent,
        child: SizedBox(
          height: 68,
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
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            decoration: BoxDecoration(
                              color: i == index
                                  ? c.accent.withValues(alpha: .32)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            height: 31,
                            width: 54,
                            child: Icon(
                              i == index ? items[i].$2 : items[i].$1,
                              color: i == index ? c.ink : c.ink3,
                              size: 23,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            items[i].$3,
                            style: TextStyle(
                              height: 1.15,
                              fontSize: 12,
                              color: i == index ? c.ink : c.ink3,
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
