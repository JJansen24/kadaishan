import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// 顶层函数，供 compute() 在 isolate 里调用。
///
/// ⚠️ 必须整批算，不能一张图一个 compute()：
/// 每次 compute 都要起一个 isolate，低端机上光是启动开销就几十毫秒，
/// 实测逐张调用会让 42 张照片扫十几秒还卡在 1/42。
List<int> _hashBatch(List<Uint8List> batch) {
  const ph = PerceptualHash();
  return [for (final b in batch) ph.hash(b)];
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
  int hash(Uint8List imageBytes) {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return 0;

    final small = img.copyResize(
      decoded,
      width: _size,
      height: _size,
      interpolation: img.Interpolation.average,
    );

    // 灰度矩阵
    final gray = Float64List(_size * _size);
    for (var y = 0; y < _size; y++) {
      for (var x = 0; x < _size; x++) {
        final p = small.getPixel(x, y);
        gray[y * _size + x] = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      }
    }

    // 2D DCT，只取左上 8×8
    final dct = Float64List(_lowFreq * _lowFreq);
    for (var v = 0; v < _lowFreq; v++) {
      for (var u = 0; u < _lowFreq; u++) {
        var sum = 0.0;
        for (var y = 0; y < _size; y++) {
          final cy = _cosTable[y * _lowFreq + v];
          final rowBase = y * _size;
          for (var x = 0; x < _size; x++) {
            sum += gray[rowBase + x] * _cosTable[x * _lowFreq + u] * cy;
          }
        }
        dct[v * _lowFreq + u] = sum;
      }
    }

    // 中位数（去掉 DC 分量后取中位数更稳）
    final tail = dct.sublist(1)..sort();
    final median = tail[tail.length ~/ 2];

    var bits = 0;
    for (var i = 1; i < 64; i++) {
      if (dct[i] > median) bits |= (1 << i);
    }
    return bits;
  }

  /// 汉明距离（0~64）
  static int distance(int a, int b) {
    var x = a ^ b;
    var count = 0;
    while (x != 0) {
      x &= x - 1;
      count++;
    }
    return count;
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
  const SimilarityCalculator({this.batchSize = 4});

  final int batchSize;

  Future<Map<String, int>> computeAll(
    List<({String id, Uint8List bytes})> inputs, {
    void Function(int done, int total)? onProgress,
  }) async {
    final out = <String, int>{};
    final total = inputs.length;
    var done = 0;

    // 一次 isolate 处理一整个 chunk，chunk 内再小批并发解码。
    // decode + DCT 是纯 CPU 重活，放主线程会让扫描期间 UI 卡成幻灯片。
    const chunk = 24;

    for (var i = 0; i < inputs.length; i += chunk) {
      final slice = inputs.sublist(
        i,
        (i + chunk).clamp(0, inputs.length),
      );
      final hashes = await compute(_hashBatch, [for (final e in slice) e.bytes]);

      for (var j = 0; j < slice.length; j++) {
        final h = hashes[j];
        if (h != 0) out[slice[j].id] = h;
      }

      done += slice.length;
      onProgress?.call(done, total);

      // 让出一帧，保证进度条能动、点击有响应
      await Future<void>.delayed(Duration.zero);
    }
    return out;
  }
}

/// 用并查集把相似的照片聚成组
///
/// 复杂度 O(n²)，对几千张是可接受的；
/// 相册特别大时调用方应先按时间窗口预筛。
List<SimilarGroup> groupSimilar(
  Map<String, int> hashes, {
  int threshold = 10,
}) {
  final ids = hashes.keys.toList();
  final parent = <String, String>{for (final id in ids) id: id};

  String find(String x) {
    var r = x;
    while (parent[r] != r) {
      r = parent[r]!;
    }
    var cur = x;
    while (parent[cur] != r) {
      final next = parent[cur]!;
      parent[cur] = r;
      cur = next;
    }
    return r;
  }

  void union(String a, String b) {
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) parent[ra] = rb;
  }

  for (var i = 0; i < ids.length; i++) {
    final hi = hashes[ids[i]]!;
    for (var j = i + 1; j < ids.length; j++) {
      if (PerceptualHash.distance(hi, hashes[ids[j]]!) <= threshold) {
        union(ids[i], ids[j]);
      }
    }
  }

  final buckets = <String, List<String>>{};
  for (final id in ids) {
    buckets.putIfAbsent(find(id), () => []).add(id);
  }

  return buckets.values.where((g) => g.length > 1).map(SimilarGroup.new).toList()
    ..sort((a, b) => b.size.compareTo(a.size));
}
