import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

typedef Fingerprint = ({int pHash, int dHash});
typedef HashInput = ({String id, Uint8List bytes});

List<Fingerprint?> _hashBatch(List<Uint8List> batch) {
  const ph = PerceptualHash();
  return [for (final b in batch) ph.fingerprint(b)];
}

/// 感知哈希（pHash）—— 本地相似照片识别
///
/// 算法：
///   1. 缩到 32×32 灰度
///   2. 做 2D DCT，取左上 8×8 低频
///   3. 与 64 个系数的中位数比较，得到 64 bit 指纹
///   4. 两张图相似度 = 汉明距离（越小越像）
///
/// 为什么用 pHash 而不是文件哈希：文件哈希只能找完全相同的文件，
/// 而用户要清理的是「连拍 / 同一场景的不同张」。
class PerceptualHash {
  const PerceptualHash();

  static const _size = 32;
  static const _lowFreq = 8;

  /// DCT 余弦表，预先算好（原版每像素现算极慢）
  static final Float64List _cosTable = _buildCosTable();

  static Float64List _buildCosTable() {
    final t = Float64List(_size * _lowFreq);
    for (var x = 0; x < _size; x++) {
      for (var u = 0; u < _lowFreq; u++) {
        t[x * _lowFreq + u] = math.cos((2 * x + 1) * u * math.pi / (2 * _size));
      }
    }
    return t;
  }

  /// 生成 64 bit 指纹。解码失败返回 0（调用方应跳过）。
  int hash(Uint8List imageBytes) => fingerprint(imageBytes)?.pHash ?? 0;

  Fingerprint? fingerprint(Uint8List imageBytes) {
    try {
      return _hash(imageBytes);
    } catch (_) {
      // 部分截断的 JPEG 会在解码时抛异常，不能让整批指纹丢失。
      return null;
    }
  }

  Fingerprint? _hash(Uint8List imageBytes) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return null;

    final small = img.copyResize(
      decoded,
      width: _size,
      height: _size,
      interpolation: img.Interpolation.average,
    );

    // 可分离 DCT，只保留 8 个水平频率，再做垂直变换。
    final rows = Float64List(_size * _lowFreq);
    for (var y = 0; y < _size; y++) {
      final row = y * _lowFreq;
      for (var x = 0; x < _size; x++) {
        final p = small.getPixel(x, y);
        final gray = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
        for (var u = 0; u < _lowFreq; u++) {
          rows[row + u] += gray * _cosTable[x * _lowFreq + u];
        }
      }
    }
    final dct = Float64List(_lowFreq * _lowFreq);
    for (var v = 0; v < _lowFreq; v++) {
      for (var y = 0; y < _size; y++) {
        final cy = _cosTable[y * _lowFreq + v];
        for (var u = 0; u < _lowFreq; u++) {
          dct[v * _lowFreq + u] += rows[y * _lowFreq + u] * cy;
        }
      }
    }

    // 中位数（去掉 DC 分量后取中位数更稳）
    final tail = dct.sublist(1)..sort();
    final median = tail[tail.length ~/ 2];

    var bits = 0;
    for (var i = 1; i < 64; i++) {
      if (dct[i] > median) bits |= (1 << i);
    }
    // 同一张 32×32 灰度缩图生成水平差分指纹，避免第二次 JPEG 解码。
    final tiny = img.copyResize(
      small,
      width: 9,
      height: 8,
      interpolation: img.Interpolation.average,
    );
    var edges = 0;
    for (var y = 0; y < 8; y++) {
      var left = tiny.getPixel(0, y).luminance;
      for (var x = 0; x < 8; x++) {
        final right = tiny.getPixel(x + 1, y).luminance;
        if (left > right) edges |= 1 << (y * 8 + x);
        left = right;
      }
    }
    return (pHash: bits, dHash: edges);
  }

  /// 汉明距离（0~64）
  static int distance(int a, int b) {
    var x = a ^ b;
    // 64 位并行位计数。无符号右移保留指纹的最高位。
    x -= (x >>> 1) & 0x5555555555555555;
    x = (x & 0x3333333333333333) + ((x >>> 2) & 0x3333333333333333);
    x = (x + (x >>> 4)) & 0x0f0f0f0f0f0f0f0f;
    return (x * 0x0101010101010101) >>> 56;
  }

  /// 默认阈值：10/64（约 84% 相同）
  static bool isSimilar(int a, int b, {int threshold = 10}) =>
      distance(a, b) <= threshold;
}

/// 相似分组
class SimilarGroup {
  SimilarGroup(this.members);
  final List<String> members;
  int get size => members.length;
}

/// 计算器 —— 分批并发，避免一次解压太多图占满内存
class SimilarityCalculator {
  const SimilarityCalculator({this.batchSize = 32}) : assert(batchSize > 0);

  final int batchSize;

  Future<Map<String, int>> computeAll(
    List<HashInput> inputs, {
    void Function(int done, int total)? onProgress,
  }) async {
    final pairs = await computePairs(inputs, onProgress: onProgress);
    return pairs.map((id, pair) => MapEntry(id, pair.pHash));
  }

  Future<Map<String, Fingerprint>> computePairs(
    List<HashInput> inputs, {
    void Function(int done, int total)? onProgress,
  }) async {
    final out = <String, Fingerprint>{};
    final total = inputs.length;
    var done = 0;

    for (var i = 0; i < inputs.length; i += batchSize) {
      final slice = inputs.sublist(i, (i + batchSize).clamp(0, inputs.length));
      final hashes = await compute(_hashBatch, [
        for (final e in slice) e.bytes,
      ]);

      for (var j = 0; j < slice.length; j++) {
        final h = hashes[j];
        if (h != null && h.pHash != 0) out[slice[j].id] = h;
      }

      done += slice.length;
      onProgress?.call(done, total);
    }
    return out;
  }
}

/// 用并查集把相似的照片聚成组
///
/// 复杂度 O(n²)，对几千张是可接受的；
/// 相册特别大时调用方应先按时间窗口预筛。
List<SimilarGroup> groupSimilar(Map<String, int> hashes, {int threshold = 10}) {
  final ids = hashes.keys.toList();
  final values = hashes.values.toList(growable: false);
  final parent = List.generate(ids.length, (i) => i);
  int root(int i) {
    while (i != parent[i]) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  // 完全相同的指纹直接合并，只比较不同的代表项。
  final unique = <int, int>{};
  for (var i = 0; i < values.length; i++) {
    parent[i] = unique.putIfAbsent(values[i], () => i);
  }
  final indices = unique.values.toList(growable: false);
  for (var i = 0; i < indices.length; i++) {
    final a = indices[i];
    for (var j = i + 1; j < indices.length; j++) {
      final b = indices[j];
      if (PerceptualHash.distance(values[a], values[b]) <= threshold) {
        parent[root(b)] = root(a);
      }
    }
  }
  final buckets = <int, List<String>>{};
  for (var i = 0; i < ids.length; i++) {
    buckets.putIfAbsent(root(i), () => []).add(ids[i]);
  }
  return buckets.values
      .where((g) => g.length > 1)
      .map(SimilarGroup.new)
      .toList()
    ..sort((a, b) => b.size.compareTo(a.size));
}

typedef PhotoSignature = ({
  String id,
  Fingerprint hash,
  double? ratio,
  int time,
});

/// 参考 photoo SimilarPhotoManager 的候选检索与排序。
/// 每组只收与首张直接匹配的照片，避免通过中间图把不相似的两端连起来。
List<SimilarGroup> matchPhotos(List<PhotoSignature> photos) {
  final bands = <int, List<int>>{};
  int bucket(int hash, int band) =>
      (band << 16) | ((hash >>> (band * 16)) & 0xffff);
  for (var i = 0; i < photos.length; i++) {
    for (var band = 0; band < 4; band++) {
      final key = bucket(photos[i].hash.pHash, band);
      (bands[key] ??= []).add(i);
    }
  }
  final assigned = <int>{};
  final groups = <SimilarGroup>[];
  for (var i = 0; i < photos.length; i++) {
    if (assigned.contains(i)) continue;
    final seed = photos[i];
    final candidates = <int>{};
    for (var band = 0; band < 4; band++) {
      candidates.addAll(bands[bucket(seed.hash.pHash, band)]!);
    }
    final matches = <({int index, int score, int p, int delta})>[];
    for (final j in candidates) {
      if (j <= i || assigned.contains(j)) continue;
      final other = photos[j];
      if (seed.ratio != null &&
          other.ratio != null &&
          (seed.ratio! - other.ratio!).abs() > 0.12) {
        continue;
      }
      final p = PerceptualHash.distance(seed.hash.pHash, other.hash.pHash);
      if (p > 14) continue;
      final d = PerceptualHash.distance(seed.hash.dHash, other.hash.dHash);
      final score = 7 * p + 3 * d;
      if (d > 10 || score > 115) continue;
      matches.add((
        index: j,
        score: score,
        p: p,
        delta: (seed.time - other.time).abs(),
      ));
    }
    if (matches.isEmpty) continue;
    matches.sort((a, b) {
      if (a.score != b.score) return a.score.compareTo(b.score);
      if (a.p != b.p) return a.p.compareTo(b.p);
      if (a.delta != b.delta) return a.delta.compareTo(b.delta);
      return photos[a.index].id.compareTo(photos[b.index].id);
    });
    final indices = [i, ...matches.take(8).map((m) => m.index)];
    assigned.addAll(indices);
    groups.add(SimilarGroup([for (final j in indices) photos[j].id]));
  }
  return groups;
}
