import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verve/gif_timing.dart';

void main() {
  test('длительность GIF-заставки считается по кадрам', () {
    final bytes = File('assets/Verve.gif').readAsBytesSync();
    // 119 кадров: 80 по 20 мс и 39 по 10 мс. Столько же показывает
    // декодер Flutter, поэтому заставка ждёт ровно один проход.
    expect(gifPlaybackDuration(bytes), const Duration(milliseconds: 1990));
  });

  test('битые данные не ломают заставку', () {
    expect(gifPlaybackDuration(Uint8List(0)), isNull);
    expect(gifPlaybackDuration(Uint8List.fromList([1, 2, 3])), isNull);
    expect(gifPlaybackDuration(Uint8List(20)), isNull);
  });
}
