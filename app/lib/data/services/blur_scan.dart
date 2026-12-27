import 'package:flutter/services.dart';

import '../models/media_item.dart';
import 'photo_detail.dart';

const blurChannel = MethodChannel('cn.fanpian/blur');

/// 先取可复用结果，再按小批检查新照片。旧平台仍用原来的缩略图算法。
class BlurScan {
  final _run = DateTime.now().microsecondsSinceEpoch.toString();
  bool _cancelled = false;
  int checked = 0, reused = 0, skipped = 0;

  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    try {
      await const MethodChannel('cn.fanpian/review')
          .invokeMethod<void>('cancel', _run);
    } on MissingPluginException {
      // 非 Android 环境只需停止派发下一批。
    } on PlatformException {
      // 当前批返回后丢弃结果。
    }
  }

  static String version(MediaItem item) {
    final modified = item.asset.modifiedDateSecond ?? 0;
    if (modified <= 0) return '';
    return '${item.asset.createDateSecond}:$modified:${item.sizeBytes}:${item.width}:${item.height}';
  }

  Future<void> scan(
    List<MediaItem> items, {
    required void Function(List<MediaItem>) onBatch,
    bool Function()? shouldStop,
  }) async {
    bool stopped() => _cancelled || (shouldStop?.call() ?? false);
    final pending = <MediaItem>[];
    bool native = true;

    Future<Map<String, double>> read(
      String method,
      List<MediaItem> batch,
    ) async {
      if (native) {
        try {
          final scores = await blurChannel.invokeMapMethod<String, double>(
            method,
            {
              'run': _run,
              'rows': {for (final item in batch) item.id: version(item)},
            },
          );
          if (scores != null) return scores;
        } on MissingPluginException {
          // 兼容无原生分析器的运行环境。
        } on PlatformException {
          // 原生分析不可用时改用旧算法。
        }
        native = false;
      }
      if (method == 'cached' || stopped()) return {};
      final scores = await measureDetails(batch);
      return {for (final (i, score) in scores.indexed) batch[i].id: ?score};
    }

    void collect(
      List<MediaItem> batch,
      Map<String, double> scores, {
      required bool cached,
    }) {
      final matches = <MediaItem>[];
      for (final item in batch) {
        final score = scores[item.id];
        if (cached && score == null) {
          pending.add(item);
          continue;
        }
        checked++;
        if (cached) reused++;
        if (score == null || score < 0) {
          skipped++;
        } else if (score < 36) {
          matches.add(item);
        }
      }
      onBatch(matches);
    }

    for (var i = 0; i < items.length && !stopped(); i += 400) {
      final batch = items.skip(i).take(400).toList();
      final cached = await read('cached', batch);
      if (stopped()) return;
      collect(batch, cached, cached: true);
    }
    for (var i = 0; i < pending.length && !stopped();) {
      final batch = pending.skip(i).take(i == 0 ? 4 : 12).toList();
      final scores = await read('measure', batch);
      if (stopped()) return;
      collect(batch, scores, cached: false);
      i += batch.length;
    }
  }
}
