import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/media_thumb.dart';

/// 两张图各自缓存模糊层，划卡只改变透明度。下一张成为主图时沿用同一层。
class PhotoBackdrop extends StatelessWidget {
  const PhotoBackdrop({
    super.key,
    required this.current,
    required this.next,
    required this.progress,
  });
  final MediaItem current;
  final MediaItem? next;
  final ValueListenable<(String?, double)> progress;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final alpha = context.isDark ? .105 : .155;
    final sigma = DeviceProfile.lowEnd ? 19.0 : 28.0;
    final filter = ImageFilter.blur(
      sigmaX: sigma,
      sigmaY: sigma,
      tileMode: TileMode.clamp,
    );
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final item in [current, if (!reduced && next != null) next!])
            ValueListenableBuilder(
              key: ValueKey(item.id),
              valueListenable: progress,
              builder: (context, value, child) {
                final t = !reduced && next != null && value.$1 == current.id
                    ? value.$2
                    : 0.0;
                return Opacity(
                  opacity: alpha * (item == current ? 1 - t : t),
                  child: child,
                );
              },
              child: RepaintBoundary(
                child: ImageFiltered(
                  imageFilter: filter,
                  child: MediaThumb(
                    item: item,
                    // 与前景用同一缓存键，共享进行中的请求和解码结果。
                    size: DeviceProfile.cardThumb(context.sw),
                    showVideoBadge: false,
                    darkPlaceholder: true,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
