import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';

/// 同一尺寸的缩略图上比较边缘强度。纯色、过暗、损坏的样本不做判断。
double? detailScore(Uint8List bytes) {
  try {
    final source = img.decodeImage(bytes);
    if (source == null || math.min(source.width, source.height) < 48) {
      return null;
    }
    final image = img.copyResize(
      source,
      width: 192,
      height: 192,
      interpolation: img.Interpolation.average,
    );
    const w = 192;
    final luma = Float32List(w * w);
    double sum = 0, squares = 0, energy = 0;
    for (final p in image) {
      final y = p.luminance.toDouble();
      luma[p.y * w + p.x] = y;
      sum += y;
      squares += y * y;
    }
    final variance = squares / luma.length - math.pow(sum / luma.length, 2);
    if (variance < 144) return null;
    for (var y = 1; y < w - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final edge =
            4 * luma[i] - luma[i - 1] - luma[i + 1] - luma[i - w] - luma[i + w];
        energy += edge * edge;
      }
    }
    return energy / ((w - 2) * (w - 2));
  } catch (_) {
    return null;
  }
}

Future<Uint8List?> detailSample(MediaItem item) async {
  try {
    return await item.asset.thumbnailDataWithSize(
      const ThumbnailSize.square(320),
      quality: 90,
    );
  } catch (_) {
    return null;
  }
}

List<double?> scoreSamples(List<Uint8List?> samples) =>
    samples.map((b) => b == null ? null : detailScore(b)).toList();

Future<List<double?>> measureDetails(List<MediaItem> items) async {
  final samples = await Future.wait(items.map(detailSample));
  return compute(scoreSamples, samples);
}
