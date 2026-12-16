import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'skin_files.dart';
import 'skin_folder_data.dart';

// НАСТОЛЬНОЕ ХРАНИЛИЩЕ СКИНОВ
// Папка: Документы/Verve/Skins/<Название скина>. Внутри — skin.json и
// картинки с фиксированными именами (см. skin_files.dart). Пользователь
// открывает папку проводником, меняет файлы в Photoshop и жмёт «Обновить».

// Свои скины — настольная функция: нужна папка, которую пользователь
// открывает проводником и правит в любом редакторе. На телефонах системная
// папка приложения скрыта от файлового менеджера, поэтому там её нет.
bool get skinFsSupported =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

String? _rootCache;

Future<String?> skinRootPath() async {
  if (_rootCache != null) return _rootCache;
  try {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, "Verve", "Skins"));
    if (!await dir.exists()) await dir.create(recursive: true);
    _rootCache = dir.path;
    return _rootCache;
  } catch (_) {
    // Нет доступа к документам — скины просто недоступны.
    return null;
  }
}

Future<List<SkinFolderData>> scanSkins() async {
  final root = await skinRootPath();
  if (root == null) return const [];
  final result = <SkinFolderData>[];
  try {
    await for (final item in Directory(root).list(followLinks: false)) {
      if (item is! Directory) continue;
      final folder = p.basename(item.path);
      Map<String, dynamic> manifest = const {};
      final manifestFile = File(p.join(item.path, "skin.json"));
      if (await manifestFile.exists()) {
        try {
          var text = await manifestFile.readAsString();
          // Блокнот любит сохранять UTF-8 с BOM — jsonDecode с ним падает.
          if (text.startsWith("\uFEFF")) text = text.substring(1);
          final decoded = jsonDecode(text);
          if (decoded is Map<String, dynamic>) manifest = decoded;
        } catch (_) {
          // Битый JSON — скин всё равно показываем под именем папки.
        }
      }
      final files = <String>{};
      await for (final entry in item.list(followLinks: false)) {
        if (entry is File) {
          final name = p.basename(entry.path);
          if (skinFileNames.contains(name)) files.add(name);
        }
      }
      result.add(
        SkinFolderData(
          path: item.path,
          folder: folder,
          manifest: manifest,
          files: files,
        ),
      );
    }
  } catch (_) {
    return const [];
  }
  result.sort(
    (a, b) => a.folder.toLowerCase().compareTo(b.folder.toLowerCase()),
  );
  return result;
}

Future<Map<String, Uint8List>> readSkinFiles(String path) async {
  final out = <String, Uint8List>{};
  final dir = Directory(path);
  if (!await dir.exists()) return out;
  try {
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = p.basename(entry.path);
      if (!bundledSkinAssets.containsKey(name)) continue;
      try {
        out[name] = await entry.readAsBytes();
      } catch (_) {
        // Один нечитаемый файл не должен ломать весь скин.
      }
    }
  } catch (_) {
    return const {};
  }
  return out;
}

// Создаёт папку скина и кладёт в неё шаблон (все встроенные картинки,
// skin.json и README). Возвращает путь или null, если писать некуда.
Future<String?> createSkinFolder(
  String name,
  Map<String, Uint8List> files,
  String manifestJson,
  String readme,
) async {
  final root = await skinRootPath();
  if (root == null) return null;
  final base = _safeFolderName(name);
  var dir = Directory(p.join(root, base));
  var index = 2;
  while (await dir.exists()) {
    dir = Directory(p.join(root, "$base $index"));
    index++;
  }
  await dir.create(recursive: true);
  for (final entry in files.entries) {
    final file = File(p.join(dir.path, entry.key));
    await file.writeAsBytes(entry.value, flush: true);
  }
  await File(p.join(dir.path, "skin.json")).writeAsString(manifestJson);
  await File(p.join(dir.path, "README.txt")).writeAsString(readme);
  return dir.path;
}

// Удаляет папку скина целиком. false — папку не нашли или она занята.
Future<bool> deleteSkinFolder(String path) async {
  try {
    final dir = Directory(path);
    if (!await dir.exists()) return false;
    await dir.delete(recursive: true);
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> openInFileManager(String path) async {
  final dir = Directory(path);
  try {
    if (!await dir.exists()) await dir.create(recursive: true);
    if (Platform.isWindows) {
      await Process.start("explorer", [path], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.start("open", [path], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      await Process.start("xdg-open", [path], mode: ProcessStartMode.detached);
    }
  } catch (_) {
    // Проводник не запустился — путь всё равно показан в настройках.
  }
}

// Имя папки не должно содержать символов, запрещённых в файловых системах.
String _safeFolderName(String name) {
  var clean = name.trim().replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), "_");
  clean = clean.replaceAll(RegExp(r"\s+"), " ");
  if (clean.isEmpty) clean = "Skin";
  if (clean.length > 60) clean = clean.substring(0, 60).trim();
  return clean;
}
