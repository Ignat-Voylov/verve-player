import 'dart:ui' as ui;

import 'package:flutter/services.dart';

// Загрузка одной картинки из assets в ui.Image — общая для спрайтовых
// кнопок и для картинок полосы перемотки.
Future<ui.Image> loadSprite(String asset) async {
  final data = await rootBundle.load(asset);
  return decodeSprite(data.buffer.asUint8List());
}

// То же для байтов из папки скина.
Future<ui.Image> decodeSprite(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}
