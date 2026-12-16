import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'app_theme.dart';
import 'skin_files.dart';
import 'skin_folder_data.dart';
import 'skin_fs.dart';

// ПОЛЬЗОВАТЕЛЬСКИЕ СКИНЫ
// Как в osu!: скин — это папка с картинками и skin.json. Пользователь
// открывает папку, рисует свои иконки в любом редакторе, кладёт файлы с
// нужными именами и применяет скин во вкладке «Skins». Недостающие файлы
// берутся из встроенного набора, поэтому скин может быть частичным.

class CustomSkin {
  const CustomSkin({
    required this.path,
    required this.folder,
    required this.name,
    required this.author,
    required this.palette,
    required this.tintIcons,
    required this.files,
  });

  final String path;
  final String folder;
  final String name;
  final String author;
  final VervePalette palette;
  final bool tintIcons;
  final Set<String> files;

  bool get isLight => palette.isLight;

  // Чего не хватает в папке — показываем в настройках, чтобы автор скина
  // видел, какие файлы ещё можно нарисовать.
  List<String> get missingFiles => [
    for (final name in skinFileNames)
      if (!files.contains(name)) name,
  ];
}

class SkinManager extends ChangeNotifier {
  SkinManager._();

  static final SkinManager instance = SkinManager._();

  bool get supported => skinFsSupported;

  String? _rootPath;
  String? get rootPath => _rootPath;

  List<CustomSkin> _skins = const [];
  List<CustomSkin> get skins => List.unmodifiable(_skins);

  CustomSkin? _active;
  CustomSkin? get active => _active;

  Map<String, Uint8List> _images = const {};

  // Растёт при каждой смене картинок: по нему виджеты понимают, что
  // закэшированные ui.Image пора перечитать.
  int _revision = 0;
  int get revision => _revision;

  bool get tintIcons => _active?.tintIcons ?? true;

  // Читаем список папок до первого кадра, чтобы сохранённый скин применился
  // сразу и приложение не мигнуло чужими цветами.
  Future<void> init() async {
    if (!supported) return;
    _rootPath = await skinRootPath();
    await refresh();
  }

  Future<void> refresh() async {
    if (!supported) return;
    final folders = await scanSkins();
    final scanned = <CustomSkin>[];
    for (final folder in folders) {
      final skin = _fromFolder(folder);
      if (skin != null) scanned.add(skin);
    }
    _skins = scanned;
    final current = _active;
    if (current != null) {
      _active = _find(current.path);
      if (_active == null) {
        _images = const {};
        _revision++;
      } else {
        _images = await readSkinFiles(_active!.path);
        _revision++;
      }
    }
    notifyListeners();
  }

  Future<bool> activate(CustomSkin skin) async {
    if (!supported) return false;
    _active = skin;
    _images = await readSkinFiles(skin.path);
    _revision++;
    notifyListeners();
    return true;
  }

  void deactivate() {
    if (_active == null) return;
    _active = null;
    _images = const {};
    _revision++;
    notifyListeners();
  }

  Future<bool> activateByPath(String path) async {
    final skin = _find(path);
    if (skin == null) return false;
    return activate(skin);
  }

  // Байты файла: сначала из папки скина, потом встроенные.
  Uint8List? bytes(String file) => _images[file];

  bool hasCustom(String file) => _images.containsKey(file);

  // Для Image: кастомный файл — MemoryImage, иначе AssetImage.
  ImageProvider? provider(String file) {
    final custom = _images[file];
    if (custom != null) return MemoryImage(custom);
    final asset = bundledSkinAssets[file];
    return asset == null ? null : AssetImage(asset);
  }

  Future<Uint8List?> loadBytes(String file) async {
    final custom = _images[file];
    if (custom != null) return custom;
    final asset = bundledSkinAssets[file];
    if (asset == null) return null;
    try {
      final data = await rootBundle.load(asset);
      return data.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  Future<void> openRoot() async {
    final path = _rootPath;
    if (path != null) await openInFileManager(path);
  }

  Future<void> openSkin(CustomSkin skin) => openInFileManager(skin.path);

  // Удаляет папку скина с диска. Если удалили активный скин, приложение
  // остаётся без пользовательской палитры: вызывающий код включит встроенную.
  Future<bool> deleteSkin(CustomSkin skin) async {
    if (!supported) return false;
    final removed = await deleteSkinFolder(skin.path);
    if (!removed) return false;
    final wasActive = _active?.path == skin.path;
    _skins = [
      for (final item in _skins)
        if (item.path != skin.path) item,
    ];
    if (wasActive) {
      _active = null;
      _images = const {};
      _revision++;
    }
    notifyListeners();
    return true;
  }

  // Создаёт папку-шаблон: все встроенные картинки + skin.json + README.
  // Пользователю остаётся открыть её и заменить файлы своими.
  Future<CustomSkin?> createSkin(String name) async {
    if (!supported) return null;
    final files = <String, Uint8List>{};
    for (final entry in bundledSkinAssets.entries) {
      final data = await rootBundle.load(entry.value);
      files[entry.key] = data.buffer.asUint8List();
    }
    final manifest = const JsonEncoder.withIndent("  ").convert({
      "name": name.trim(),
      "author": "",
      "base": "dark",
      "light": false,
      "tintIcons": true,
      "colors": <String, String>{},
    });
    final path = await createSkinFolder(name, files, manifest, _readme);
    if (path == null) return null;
    await refresh();
    final created = _find(path);
    if (created != null) await openInFileManager(path);
    return created;
  }

  CustomSkin? _find(String path) {
    for (final skin in _skins) {
      if (skin.path == path) return skin;
    }
    return null;
  }

  CustomSkin? _fromFolder(SkinFolderData data) {
    final manifest = data.manifest;
    return CustomSkin(
      path: data.path,
      folder: data.folder,
      name: skinDisplayName(manifest, data.folder),
      author: (manifest["author"] as String?)?.trim() ?? "",
      palette: skinPaletteFromManifest(manifest),
      tintIcons: manifest["tintIcons"] != false,
      files: data.files,
    );
  }

  static const String _readme = """
VERVE — СВОЙ СКИН
==================

1. Меняйте картинки в этой папке, сохраняя имена файлов.
2. Недостающие файлы можно удалить — приложение возьмёт встроенные.
3. Нажмите «Обновить» на вкладке Skins, чтобы применить изменения.

skin.json
---------
name      — название скина в списке
author    — автор (показывается под названием)
base      — "dark" или "light": основа палитры
light     — true, если скин светлый (влияет на подложки и контраст)
tintIcons — true: иконки перекрашиваются в цвет интерфейса;
            false: показываются как нарисованы (для цветных иконок)
colors    — необязательные цвета: background, ink, inkDim, surface,
            border, purple, purpleDeep, purpleLight, danger,
            dangerSurface, dangerBorder, dangerInk
            Формат: "#RRGGBB" или "#AARRGGBB".

ФАЙЛЫ
-----
search.png / search_active.png         62×62, белые иконки панели
favorites.png / favorites_active.png
library.png / library_active.png
profile.png / profile_active.png
settings.png / settings_active.png

volume_high.png / volume_low.png / volume_off.png   62×62

previous_mini.png / play_mini.png / pause_mini.png / next_mini.png
                                       37×50, белые кнопки мини-плеера

empty_track.png / filled_track.png     975×50, полоса перемотки
thumb.png                              21×50, бегунок (полоса в центре)

Verve.gif                              логотип на заставке, если видео
                                       недоступно (Windows/Linux). На
                                       управление плеером не влияет.

previous.png / next.png                8 кадров в ряд, высота 201
to_playing.png / to_paused.png         13 кадров в ряд, высота 201
                                       (большие кнопки плеера)

Белые иконки перекрашиваются в цвет текста автоматически. Если нарисовать
цветные, поставьте "tintIcons": false.

Verve — локальный плеер. Папка со скинами:
Документы/Verve/Skins
""";
}

// РАЗБОР skin.json
// Отдельно от SkinManager: чистые функции без диска и виджетов, поэтому
// их удобно проверять тестами.

// Название скина: из манифеста, иначе — имя папки.
String skinDisplayName(Map<String, dynamic> manifest, String folder) {
  final name = manifest["name"];
  if (name is! String) return folder;
  final trimmed = name.trim();
  return trimmed.isEmpty ? folder : trimmed;
}

// База (тёмная или светлая) плюс свои цвета поверх неё. Незнакомые ключи
// и битые значения игнорируются — скин остаётся рабочим.
VervePalette skinPaletteFromManifest(Map<String, dynamic> manifest) {
  final baseName = (manifest["base"] as String?)?.trim().toLowerCase();
  final base = paletteOf(baseName == "light" ? AppSkin.light : AppSkin.dark);
  final colors = manifest["colors"];
  final map = colors is Map ? colors : const {};
  Color? color(String key) => parseSkinColor(map[key]);
  final light = manifest["light"] is bool
      ? manifest["light"] as bool
      : base.isLight;
  return base.copyWith(
    background: color("background"),
    ink: color("ink"),
    inkDim: color("inkDim"),
    surface: color("surface"),
    border: color("border"),
    purple: color("purple"),
    purpleDeep: color("purpleDeep"),
    purpleLight: color("purpleLight"),
    danger: color("danger"),
    dangerSurface: color("dangerSurface"),
    dangerBorder: color("dangerBorder"),
    dangerInk: color("dangerInk"),
    isLight: light,
  );
}

// #RGB, #RRGGBB и #AARRGGBB — привычные форматы для авторов скинов.
Color? parseSkinColor(Object? value) {
  if (value is! String) return null;
  var text = value.trim().replaceFirst("#", "");
  if (text.length == 3) {
    text = text.split("").map((c) => "$c$c").join();
  }
  if (text.length == 6) text = "FF$text";
  if (text.length != 8) return null;
  final parsed = int.tryParse(text, radix: 16);
  return parsed == null ? null : Color(parsed);
}
