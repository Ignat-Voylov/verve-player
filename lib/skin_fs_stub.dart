import 'dart:typed_data';

import 'skin_folder_data.dart';

// ВЕБ-ЗАГЛУШКА
// В браузере нет пользовательской файловой папки, поэтому свои скины
// недоступны: остаются только встроенные тёмный и белый. Вкладка «Skins»
// в этом случае показывает подсказку про настольную версию.

bool get skinFsSupported => false;

Future<String?> skinRootPath() async => null;

Future<List<SkinFolderData>> scanSkins() async => const [];

Future<Map<String, Uint8List>> readSkinFiles(String path) async => const {};

Future<String?> createSkinFolder(
  String name,
  Map<String, Uint8List> files,
  String manifestJson,
  String readme,
) async => null;

Future<bool> deleteSkinFolder(String path) async => false;

Future<void> openInFileManager(String path) async {}
