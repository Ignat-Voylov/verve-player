import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'cover_store_base.dart';

CoverStore createCoverStore() => IoCoverStore();

// Обложки на диске: отдельная папка рядом с настройками приложения.
// Музыкальную папку не трогаем — при её смене обложки остаются на месте.
class IoCoverStore implements CoverStore {
  @override
  bool get supportsFiles => true;

  @override
  Future<String> save(String trackId, String fileName, Uint8List bytes) async {
    final docs = await getApplicationSupportDirectory();
    final dir = Directory(p.join(docs.path, 'Verve', 'Covers'));
    await dir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final target = p.join(dir.path, 'cover_$stamp${_extension(fileName)}');
    await File(target).writeAsBytes(bytes, flush: true);
    return 'file:${p.normalize(target)}';
  }

  @override
  Future<Uint8List?> loadBytes(String key) async {
    if (key.startsWith('file:')) {
      try {
        final file = File(key.substring(5));
        if (await file.exists()) return await file.readAsBytes();
      } catch (_) {
        return null;
      }
      return null;
    }
    return loadSharedCoverBytes(key);
  }

  @override
  ImageProvider? provider(String key) {
    if (key.startsWith('file:')) return FileImage(File(key.substring(5)));
    return sharedCoverProvider(key);
  }

  @override
  Future<void> remove(String? key) async {
    if (key == null || !key.startsWith('file:')) return;
    try {
      final file = File(key.substring(5));
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Файл уже удалён или занят — запись в настройках всё равно чистим.
    }
  }

  // Расширение берём только из белого списка: имя приходит из выбора файла.
  String _extension(String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    return const {
          '.png',
          '.jpg',
          '.jpeg',
          '.gif',
          '.webp',
          '.bmp',
        }.contains(ext)
        ? ext
        : '.png';
  }
}
