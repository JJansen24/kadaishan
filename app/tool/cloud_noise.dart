// Regenerate with dart run tool/cloud_noise.dart. R = density, G = sun exposure.
// Periodic noise keeps both depth planes seamless as they move independently.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const size = 768;
double smooth(double x) => x * x * (3 - 2 * x);
double mix(double a, double b, double t) => a + (b - a) * t;

void main() {
  final rng = Random(48);
  final field = Float64List(size * size);
  int index(int x, int y) => (y % size) * size + (x % size);
  var gain = .42;
  for (var n = 6; n <= 384; n *= 2) {
    final cells = List.generate(n * n, (_) => rng.nextDouble() * 2 - 1);
    double cell(int x, int y) => cells[(y % n) * n + (x % n)];
    for (var y = 0; y < size; y++) {
      final v = n * y / size;
      final j = v.floor();
      for (var x = 0; x < size; x++) {
        final u = n * x / size;
        final i = u.floor();
        final t = smooth(u - i);
        final value = mix(
          mix(cell(i, j), cell(i + 1, j), t),
          mix(cell(i, j + 1), cell(i + 1, j + 1), t),
          smooth(v - j),
        );
        field[index(x, y)] += gain * value;
      }
    }
    gain *= .62;
  }
  final image = img.Image(width: size + 1, height: size + 1);
  int channel(double x) => (255 * x.clamp(0, 1)).round();
  for (var y = 0; y <= size; y++) {
    for (var x = 0; x <= size; x++) {
      final h = field[index(x, y)];
      double light(int d) => h - field[index(x - d, y - d)];
      final exposure = light(3) * .85 + light(11) * .58 + light(31) * .34;
      image.setPixelRgb(x, y, channel(.5 + .85 * h), channel(.5 + exposure), 0);
    }
  }
  File('assets/clouds/atmosphere.png').writeAsBytesSync(img.encodePng(image));
}
