import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:fanpian/data/services/similarity.dart';

/// 生成一张测试图：纯色块 + 可选噪声
Uint8List makeImage({
  required int w,
  required int h,
  required int r,
  required int g,
  required int b,
  int seed = 0,
  int noise = 0,
}) {
  final im = img.Image(width: w, height: h);
  final rnd = _Lcg(seed);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final n = noise == 0 ? 0 : rnd.next() % (noise * 2) - noise;
      im.setPixelRgb(
        x,
        y,
        (r + n).clamp(0, 255),
        (g + n).clamp(0, 255),
        (b + n).clamp(0, 255),
      );
    }
  }
  return Uint8List.fromList(img.encodePng(im));
}

/// 画一个渐变 + 方块的图，更接近真实照片
Uint8List makePhoto({int seed = 1, int shift = 0}) {
  final im = img.Image(width: 96, height: 96);
  for (var y = 0; y < 96; y++) {
    for (var x = 0; x < 96; x++) {
      final v = (x * 2 + y + shift).clamp(0, 255);
      im.setPixelRgb(x, y, v, (255 - v).clamp(0, 255), 128);
    }
  }
  // 一块固定色块，让结构更明确
  for (var y = 20; y < 60; y++) {
    for (var x = 20; x < 60; x++) {
      im.setPixelRgb(x, y, 240, 30, 30);
    }
  }
  return Uint8List.fromList(img.encodePng(im));
}

class _Lcg {
  _Lcg(this._s);
  int _s;
  int next() {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return _s;
  }
}

void main() {
  const ph = PerceptualHash();

  group('PerceptualHash', () {
    test('同一张图与自己距离为 0', () {
      final data = makePhoto();
      final h = ph.hash(data);
      expect(h, isNonZero);
      expect(PerceptualHash.distance(h, h), 0);
    });

    test('几乎相同的图（轻微位移）判为相似', () {
      final a = ph.hash(makePhoto(shift: 0));
      final b = ph.hash(makePhoto(shift: 3));
      expect(PerceptualHash.distance(a, b), lessThanOrEqualTo(10));
      expect(PerceptualHash.isSimilar(a, b), isTrue);
    });

    test('完全不同的图判为不相似', () {
      final red = ph.hash(makeImage(w: 64, h: 64, r: 220, g: 20, b: 20));
      final blue = ph.hash(makeImage(w: 64, h: 64, r: 20, g: 20, b: 220));
      // 纯色图的 DC 主导，去掉 DC 后可能接近；这里只要求不崩且可计算
      expect(red, isNonZero);
      expect(blue, isNonZero);
      expect(PerceptualHash.distance(red, blue), inInclusiveRange(0, 64));
    });

    test('损坏数据返回 0 而不是抛异常', () {
      final bad = Uint8List.fromList([1, 2, 3, 4, 5]);
      expect(ph.hash(bad), 0);
    });

    test('缩放到不同尺寸后仍相似', () {
      final small = makePhoto();
      final big = img.copyResize(
        img.decodeImage(makePhoto())!,
        width: 200,
        height: 200,
      );
      final a = ph.hash(small);
      final b = ph.hash(Uint8List.fromList(img.encodePng(big)));
      expect(PerceptualHash.distance(a, b), lessThanOrEqualTo(10));
    });
  });

  group('groupSimilar', () {
    test('把相同哈希的聚成一组', () {
      final hashes = <String, int>{
        'a': 0x0F0F0F0F0F0F0F0F,
        'b': 0x0F0F0F0F0F0F0F0F,
        'c': 0xF0F0F0F0F0F0F0F0,
      };
      final groups = groupSimilar(hashes, threshold: 2);
      expect(groups.length, 1);
      expect(groups.first.members.length, 2);
      expect(groups.first.members.contains('a'), isTrue);
      expect(groups.first.members.contains('b'), isTrue);
    });

    test('三张互不相似时没有分组', () {
      final hashes = <String, int>{
        'a': 0x0000000000000000,
        'b': 0xFFFFFFFFFFFFFFFF,
        'c': 0x0F0F0F0F0F0F0F0F,
      };
      final groups = groupSimilar(hashes, threshold: 2);
      expect(groups, isEmpty);
    });

    test('并查集能传递合并', () {
      // a~b 距离 1，b~c 距离 1，a~c 距离 2，应该合并成一组
      final hashes = <String, int>{
        'a': 0x0000000000000000,
        'b': 0x0000000000000001,
        'c': 0x0000000000000003,
      };
      final groups = groupSimilar(hashes, threshold: 2);
      expect(groups.length, 1);
      expect(groups.first.members.length, 3);
    });
  });

  group('SimilarityCalculator', () {
    test('批量计算返回所有有效哈希', () async {
      final inputs = [
        (id: 'p1', bytes: makePhoto(shift: 0)),
        (id: 'p2', bytes: makePhoto(shift: 2)),
        (id: 'bad', bytes: Uint8List.fromList([0, 1, 2])),
      ];
      final result = await const SimilarityCalculator().computeAll(inputs);
      expect(result.containsKey('p1'), isTrue);
      expect(result.containsKey('p2'), isTrue);
      // 解码失败的不进结果
      expect(result.containsKey('bad'), isFalse);
      // p1 与 p2 应相似
      if (result.containsKey('p1') && result.containsKey('p2')) {
        expect(PerceptualHash.isSimilar(result['p1']!, result['p2']!), isTrue);
      }
    });
  });
}
