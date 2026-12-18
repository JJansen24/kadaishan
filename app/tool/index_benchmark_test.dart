import 'dart:math';

import 'package:fanpian/data/services/similarity.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

// flutter test --no-pub tool/index_benchmark_test.dart -r expanded
void main() {
  test('固定 JPEG 样本与 2000 张分组，预热后取五次中位数', () async {
    final random = Random(42);
    final source = img.Image(width: 160, height: 160);
    for (final pixel in source) {
      pixel.setRgb(pixel.x, pixel.y, random.nextInt(256));
    }
    final bytes = img.encodeJpg(source, quality: 70);
    final batch = List.generate(192, (i) => (id: '$i', bytes: bytes));
    final map = {
      for (var i = 0; i < 2000; i++)
        '$i': (random.nextInt(1 << 32) << 32) | random.nextInt(1 << 32),
    };
    final photos = [
      for (final entry in map.entries)
        (
          id: entry.key,
          hash: (pHash: entry.value, dHash: entry.value ^ 42),
          ratio: 1.0,
          time: 1,
        ),
    ];
    final hash = <int>[], group = <int>[], lsh = <int>[];
    for (var i = 0; i <= 5; i++) {
      final sw = Stopwatch()..start();
      final result = await const SimilarityCalculator().computeAll(batch);
      if (i > 0) hash.add(sw.elapsedMicroseconds);
      expect(result, hasLength(batch.length));
      sw.reset();
      groupSimilar(map);
      if (i > 0) group.add(sw.elapsedMicroseconds);
      sw.reset();
      matchPhotos(photos);
      if (i > 0) lsh.add(sw.elapsedMicroseconds);
    }
    hash.sort();
    group.sort();
    lsh.sort();
    // ignore: avoid_print
    print(
      'hash192 = ${hash[2] / 1000} ms, group2000 = ${group[2] / 1000} ms, matchPhotos2000 = ${lsh[2] / 1000} ms',
    );
  });
}
