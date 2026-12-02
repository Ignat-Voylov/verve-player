import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

// ОБЛОЖКИ ТРЕКОВ
// Встроенных картинок три: новая музыка получает одну из них случайно,
// но всегда одну и ту же для конкретного трека. Своя обложка (фото или GIF)
// хранится отдельно от аудиофайла и переживает перезапуск приложения.
const List<String> defaultCoverAssets = <String>[
  'assets/covers/RANDOM1.png',
  'assets/covers/RANDOM2.png',
  'assets/covers/RANDOM3.png',
];

// Стабильный выбор обложки по id: FNV-1a не зависит от запуска, поэтому
// трек не «переодевается» при каждом открытии библиотеки.
String defaultCoverAssetFor(String trackId) {
  var hash = 0x811C9DC5;
  for (final code in trackId.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return defaultCoverAssets[hash % defaultCoverAssets.length];
}

String defaultCoverFor(String trackId) =>
    assetCoverKey(defaultCoverAssetFor(trackId));

// Случайная встроенная обложка, не совпадающая с текущей. Общая для
// кнопки «Случайная» в редакторе и для случайной смены из меню трека.
String pickRandomCoverKey({String? except}) {
  final options = <String>[
    for (final asset in defaultCoverAssets)
      if (assetCoverKey(asset) != except) assetCoverKey(asset),
  ];
  if (options.isEmpty) return assetCoverKey(defaultCoverAssets.first);
  return options[math.Random().nextInt(options.length)];
}

// Ключи обложек: asset: — встроенная картинка, file: — файл на диске,
// data: — картинка внутри настроек (браузер и мобильные).
String assetCoverKey(String asset) => 'asset:$asset';

const String defaultCoverFallback = 'assets/covers/RANDOM1.png';

// Общая часть для всех платформ: asset: и data: читаются одинаково.
Future<Uint8List?> loadSharedCoverBytes(String key) async {
  if (key.startsWith('asset:')) {
    try {
      final data = await rootBundle.load(key.substring(6));
      return data.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }
  if (key.startsWith('data:')) return decodeDataCover(key);
  return null;
}

Uint8List? decodeDataCover(String key) {
  final comma = key.indexOf(',');
  if (comma < 0) return null;
  try {
    return base64Decode(key.substring(comma + 1));
  } catch (_) {
    return null;
  }
}

ImageProvider? sharedCoverProvider(String key) {
  if (key.startsWith('asset:')) return AssetImage(key.substring(6));
  if (key.startsWith('data:')) {
    final bytes = decodeDataCover(key);
    return bytes == null ? null : MemoryImage(bytes);
  }
  return null;
}

// Хранилище пользовательских обложек. На диске это файлы в папке
// приложения, в браузере — data-ссылка прямо в настройках.
abstract class CoverStore {
  bool get supportsFiles;

  Future<String> save(String trackId, String fileName, Uint8List bytes);

  Future<Uint8List?> loadBytes(String key);

  ImageProvider? provider(String key);

  Future<void> remove(String? key);
}
