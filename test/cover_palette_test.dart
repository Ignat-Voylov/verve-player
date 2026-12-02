import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verve/cover_palette.dart';

// Собирает RGBA-картинку из долей цветов (доля — сколько пикселей закрасить).
Uint8List _pixels(Map<List<int>, double> parts, {int count = 1600}) {
  final bytes = Uint8List(count * 4);
  var index = 0;
  parts.forEach((rgb, share) {
    final n = (count * share).round();
    for (var i = 0; i < n && index < count; i++, index++) {
      bytes[index * 4] = rgb[0];
      bytes[index * 4 + 1] = rgb[1];
      bytes[index * 4 + 2] = rgb[2];
      bytes[index * 4 + 3] = 255;
    }
  });
  return bytes;
}

double _hueOf(int rgb) {
  final r = ((rgb >> 16) & 0xFF) / 255;
  final g = ((rgb >> 8) & 0xFF) / 255;
  final b = (rgb & 0xFF) / 255;
  final max = math.max(r, math.max(g, b));
  final min = math.min(r, math.min(g, b));
  final d = max - min;
  if (d == 0) return 0;
  double h;
  if (max == r) {
    h = ((g - b) / d) % 6;
  } else if (max == g) {
    h = (b - r) / d + 2;
  } else {
    h = (r - g) / d + 4;
  }
  return (h * 60 + 360) % 360;
}

double _distance(double a, double b) {
  final d = (a - b).abs();
  return math.min(d, 360 - d);
}

void main() {
  test('бирюзовая обложка даёт бирюзовое свечение', () {
    final palette = CoverPalette.fromRgba(
      _pixels({
        [0, 180, 180]: 0.7,
        [240, 140, 30]: 0.3,
      }),
    );
    expect(_distance(_hueOf(palette.primary), 180), lessThan(20));
    expect(_distance(_hueOf(palette.secondary), 30), lessThan(20));
  });

  test('красная обложка не остаётся фиолетовой', () {
    final palette = CoverPalette.fromRgba(
      _pixels({
        [200, 30, 40]: 0.8,
        [250, 220, 60]: 0.2,
      }),
    );
    expect(_distance(_hueOf(palette.primary), 355), lessThan(20));
    expect(palette.primary, isNot(CoverPalette.fallback.primary));
  });

  test('чёрно-белая обложка уходит в фирменный фиолетовый', () {
    final palette = CoverPalette.fromRgba(
      _pixels({
        [255, 255, 255]: 0.3,
        [0, 0, 0]: 0.7,
      }),
    );
    expect(palette.primary, CoverPalette.fallback.primary);
    expect(palette.secondary, CoverPalette.fallback.secondary);
    expect(palette.accent, CoverPalette.fallback.accent);
  });

  test('один цвет достраивает два соседних оттенка', () {
    final palette = CoverPalette.fromRgba(
      _pixels({
        [40, 160, 60]: 1,
      }),
    );
    expect(palette.primary, isNot(palette.secondary));
    expect(palette.secondary, isNot(palette.accent));
    expect(
      _distance(_hueOf(palette.primary), _hueOf(palette.secondary)),
      greaterThan(10),
    );
  });
}
