import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cover_palette.dart';
import 'library/cover_store_base.dart';

// Обложка, подготовленная для фона: размытая копия + цвета, вытащенные
// из неё. Готовится один раз на весь экран плеера.
class CoverArt {
  CoverArt({required this.image, required this.palette});

  final ui.Image image;
  final CoverPalette palette;

  void dispose() => image.dispose();
}

// Обложка трека: обычная картинка или GIF. Для фона и палитры берём кадр,
// на котором рисунок уже виден (у GIF первые кадры бывают пустыми).
// data — байты обложки; без них берём встроенную картинку.
Future<CoverArt?> loadCoverArt({
  Uint8List? data,
  CoverPalette? fallback,
}) async {
  final frame = await _coverFrame(data);
  if (frame == null) return null;
  try {
    final (palette, luminance) = await _analyze(
      frame,
      fallback ?? CoverPalette.fallback,
    );
    final image = await _blurredCover(frame, palette, _backdropGain(luminance));
    return CoverArt(image: image, palette: palette);
  } catch (_) {
    return null;
  } finally {
    frame.dispose();
  }
}

// Яркость фона подгоняем под обложку: на чёрной она почти не влияет,
// а на светлой не даёт залить экран и потерять текст.
double _backdropGain(double luminance) => (0.11 / luminance).clamp(0.20, 0.92);

Future<ui.Image?> _coverFrame(Uint8List? data) async {
  try {
    final bytes =
        data ??
        (await rootBundle.load(defaultCoverFallback)).buffer.asUint8List();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 360);
    ui.Image? image;
    // У статичной картинки кадр один, у GIF — листаем до последнего
    // (но не больше 96: длинные анимации считаем мгновенно).
    final frames = math.max(1, math.min(codec.frameCount, 96));
    for (var i = 0; i < frames; i++) {
      final frame = await codec.getNextFrame();
      image?.dispose();
      image = frame.image;
    }
    codec.dispose();
    return image;
  } catch (_) {
    return null;
  }
}

// Уменьшаем обложку до 40×40 и читаем пиксели — так палитра и яркость
// считаются мгновенно и не зависят от размера картинки.
Future<(CoverPalette, double)> _analyze(
  ui.Image frame,
  CoverPalette fallback,
) async {
  const side = 40;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(
    frame,
    Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
    Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  final small = await picture.toImage(side, side);
  picture.dispose();
  final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
  small.dispose();
  if (data == null) return (fallback, 0.0);
  final rgba = data.buffer.asUint8List();
  return (
    CoverPalette.fromRgba(rgba, fallback: fallback),
    CoverPalette.meanLuminance(rgba),
  );
}

// Готовим маленькую размытую картинку один раз: на экран она растягивается,
// поэтому качество не теряется, а размывать каждый кадр не нужно.
Future<ui.Image> _blurredCover(
  ui.Image frame,
  CoverPalette palette,
  double gain,
) async {
  const outWidth = 360.0;
  const pad = 44.0;
  final scale = outWidth / frame.width;
  final w = frame.width * scale;
  final h = frame.height * scale;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.saveLayer(
    Rect.fromLTWH(0, 0, w + pad * 2, h + pad * 2),
    Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
  );
  canvas.drawImageRect(
    frame,
    Rect.fromLTWH(0, 0, frame.width.toDouble(), frame.height.toDouble()),
    Rect.fromLTWH(pad, pad, w, h),
    Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = ColorFilter.matrix(duotoneMatrix(palette, gain)),
  );
  canvas.restore();
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (w + pad * 2).round(),
    (h + pad * 2).round(),
  );
  picture.dispose();
  return image;
}

// Двухцветный фильтр: яркость обложки окрашивается в смесь основного и
// второго цвета палитры. Раньше здесь был жёстко зашит фиолетовый.
List<double> duotoneMatrix(CoverPalette palette, double gain) {
  int channel(int rgb, int shift) => (rgb >> shift) & 0xFF;
  // 70 % основного + 30 % второго — так оттенок не уходит в один цвет.
  double mix(int shift) =>
      channel(palette.primary, shift) * 0.7 +
      channel(palette.secondary, shift) * 0.3;
  final r = mix(16), g = mix(8), b = mix(0);
  final maxChannel = math.max(r, math.max(g, b));
  // Гасим фон: обложка задаёт оттенок, но не заливает экран светом —
  // иначе на яркой обложке не читается текст.
  final k = maxChannel > 0 ? gain / maxChannel : 1;
  return <double>[
    r * k,
    r * k,
    r * k,
    0,
    0,
    g * k,
    g * k,
    g * k,
    0,
    0,
    b * k,
    b * k,
    b * k,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];
}
