import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../core/device_profile.dart';
import '../core/theme/app_theme.dart';
import '../data/models/media_item.dart';

/// 全部 / 图片 / 视频 的悬浮切换条，相簿与足迹详情共用。
class MediaFilterBar extends StatelessWidget {
  const MediaFilterBar({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final MediaFilter value;
  final ValueChanged<MediaFilter> onChanged;

  static const filters = [
    MediaFilter.all,
    MediaFilter.photo,
    MediaFilter.video,
  ];
  static const _labels = ['全部', '图片', '视频'];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final bar = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.paper.withValues(alpha: DeviceProfile.lowEnd ? .97 : .84),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: c.glassLine),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment((filters.indexOf(value) - 1).toDouble(), 0),
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              child: Container(
                height: 42,
                decoration: BoxDecoration(
                  color: c.ink,
                  borderRadius: BorderRadius.circular(26),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < filters.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: filters[i] == value,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (value != filters[i]) onChanged(filters[i]);
                      },
                      child: SizedBox(
                        height: 42,
                        child: Center(
                          child: Text(
                            _labels[i],
                            style: TextStyle(
                              color: filters[i] == value ? c.paper : c.ink2,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return Container(
      width: 250,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: .16),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: DeviceProfile.lowEnd
            ? bar
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: bar,
              ),
      ),
    );
  }
}
