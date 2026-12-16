import 'dart:math' as math;
import 'dart:typed_data';

// Цвета, вытащенные из обложки: основной, второй и акцент.
// Хранятся как 0xRRGGBB, чтобы этот файл не зависел от Flutter
// и алгоритм можно было проверить обычным тестом.
class CoverPalette {
  const CoverPalette(this.primary, this.secondary, this.accent);

  final int primary;
  final int secondary;
  final int accent;

  // Обложка без выраженных цветов (чёрно-белая) — остаёмся на фирменном
  // фиолетовом, чтобы плеер не становился серым.
  static const CoverPalette fallback = CoverPalette(
    0xA855F7,
    0x7C3AED,
    0xD56BFF,
  );

  /// Разбирает RGBA-пиксели и возвращает 2–3 цвета обложки.
  ///
  /// Считаем «вес» каждого оттенка: насыщенные и светлые пиксели важнее
  /// тёмных и блёклых. Затем берём три самых весомых оттенка, достаточно
  /// далёких друг от друга по кругу цветов.
  static CoverPalette fromRgba(
    Uint8List rgba, {
    CoverPalette fallback = CoverPalette.fallback,
  }) {
    const bucketCount = 24; // шаг 15°
    final weights = List<double>.filled(bucketCount, 0);
    final sumR = List<double>.filled(bucketCount, 0);
    final sumG = List<double>.filled(bucketCount, 0);
    final sumB = List<double>.filled(bucketCount, 0);

    for (var i = 0; i + 3 < rgba.length; i += 4) {
      if (rgba[i + 3] < 128) continue;
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      final max = math.max(r, math.max(g, b));
      final min = math.min(r, math.min(g, b));
      if (max < 26) continue; // почти чёрный
      final value = max / 255;
      final sat = max == 0 ? 0.0 : (max - min) / max;
      if (sat < 0.15) continue; // серый/белый — не задаёт оттенок

      final hue = _hue(r, g, b, max, min);
      final bucket = (hue / (360 / bucketCount)).floor() % bucketCount;
      // Насыщенность важнее яркости: блёклый фон не должен побеждать.
      final weight = sat * sat * (0.35 + value);
      weights[bucket] += weight;
      sumR[bucket] += r * weight;
      sumG[bucket] += g * weight;
      sumB[bucket] += b * weight;
    }

    final total = weights.fold<double>(0, (a, b) => a + b);
    if (total < 8) return fallback; // цветов слишком мало

    // Лучшие оттенки по весу.
    final order = List<int>.generate(bucketCount, (i) => i)
      ..sort((a, b) => weights[b].compareTo(weights[a]));

    final picked = <int>[];
    for (final bucket in order) {
      if (weights[bucket] <= 0) break;
      final hue = (bucket + 0.5) * (360 / bucketCount);
      final farEnough = picked.every((other) {
        final otherHue = (other + 0.5) * (360 / bucketCount);
        final d = (hue - otherHue).abs();
        return math.min(d, 360 - d) >= 40;
      });
      if (farEnough) picked.add(bucket);
      if (picked.length == 3) break;
    }

    int colorOf(int bucket) => _rgb(
      sumR[bucket] / weights[bucket],
      sumG[bucket] / weights[bucket],
      sumB[bucket] / weights[bucket],
    );

    final first = _vivid(colorOf(picked[0]), 0.62);
    if (picked.length == 1) {
      // Один цвет — достраиваем соседние оттенки, чтобы свечение жило.
      final h = _hsv(first);
      return CoverPalette(
        first,
        _vivid(_rgbFromHsv((h.$1 + 28) % 360, h.$2, h.$3), 0.60),
        _vivid(_rgbFromHsv((h.$1 + 330) % 360, h.$2, h.$3), 0.68),
      );
    }

    final second = _vivid(colorOf(picked[1]), 0.58);
    final third = picked.length == 3
        ? _vivid(colorOf(picked[2]), 0.66)
        : _vivid(_rgbFromHsv((_hsv(second).$1 + 40) % 360, 0.7, 0.6), 0.66);
    return CoverPalette(first, second, third);
  }

  static double _hue(int r, int g, int b, int max, int min) {
    final d = (max - min).toDouble();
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

  // Для свечения цвет должен быть заметно насыщенным и не слишком тёмным.
  static int _vivid(int rgb, double lightness) {
    final hsv = _hsv(rgb);
    return _rgbFromHsv(
      hsv.$1,
      math.max(hsv.$2, 0.55),
      math.min(math.max(hsv.$3, lightness), 0.86),
    );
  }

  static (double, double, double) _hsv(int rgb) {
    final r = ((rgb >> 16) & 0xFF) / 255;
    final g = ((rgb >> 8) & 0xFF) / 255;
    final b = (rgb & 0xFF) / 255;
    final max = math.max(r, math.max(g, b));
    final min = math.min(r, math.min(g, b));
    final d = max - min;
    final sat = max == 0 ? 0.0 : d / max;
    double hue;
    if (d == 0) {
      hue = 0;
    } else if (max == r) {
      hue = ((g - b) / d % 6) * 60;
    } else if (max == g) {
      hue = ((b - r) / d + 2) * 60;
    } else {
      hue = ((r - g) / d + 4) * 60;
    }
    if (hue < 0) hue += 360;
    return (hue, sat, max);
  }

  static int _rgbFromHsv(double h, double s, double v) {
    final c = v * s;
    final x = c * (1 - ((h / 60) % 2 - 1).abs());
    final m = v - c;
    double r, g, b;
    if (h < 60) {
      (r, g, b) = (c, x, 0);
    } else if (h < 120) {
      (r, g, b) = (x, c, 0);
    } else if (h < 180) {
      (r, g, b) = (0, c, x);
    } else if (h < 240) {
      (r, g, b) = (0, x, c);
    } else if (h < 300) {
      (r, g, b) = (x, 0, c);
    } else {
      (r, g, b) = (c, 0, x);
    }
    return _rgb((r + m) * 255, (g + m) * 255, (b + m) * 255);
  }

  static int _rgb(double r, double g, double b) =>
      (_clamp255(r) << 16) | (_clamp255(g) << 8) | _clamp255(b);

  static int _clamp255(double v) => v.round().clamp(0, 255);

  /// Средняя яркость картинки (0..1). Нужна, чтобы фон одинаково читался
  /// и на чёрной, и на светлой обложке.
  static double meanLuminance(Uint8List rgba) {
    var sum = 0.0;
    var count = 0;
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      if (rgba[i + 3] < 128) continue;
      sum +=
          (0.2126 * rgba[i] + 0.7152 * rgba[i + 1] + 0.0722 * rgba[i + 2]) /
          255;
      count++;
    }
    return count == 0 ? 0 : sum / count;
  }
}
