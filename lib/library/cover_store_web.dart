import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'cover_store_base.dart';

CoverStore createCoverStore() => WebCoverStore();

// Обложки в браузере: файловой системы нет, поэтому выбранная картинка
// сохраняется data-ссылкой в настройках и живёт вместе с библиотекой.
class WebCoverStore implements CoverStore {
  @override
  bool get supportsFiles => false;

  @override
  Future<String> save(String trackId, String fileName, Uint8List bytes) async {
    final type = switch (p.extension(fileName).toLowerCase()) {
      '.jpg' || '.jpeg' => 'image/jpeg',
      '.gif' => 'image/gif',
      '.webp' => 'image/webp',
      '.bmp' => 'image/bmp',
      _ => 'image/png',
    };
    return 'data:$type;base64,${base64Encode(bytes)}';
  }

  @override
  Future<Uint8List?> loadBytes(String key) => loadSharedCoverBytes(key);

  @override
  ImageProvider? provider(String key) => sharedCoverProvider(key);

  @override
  Future<void> remove(String? key) async {
    // В браузере обложка лежит в самих настройках: запись удаляет библиотека.
  }
}
