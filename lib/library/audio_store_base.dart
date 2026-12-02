import 'dart:typed_data';

import '../track.dart';

// ОДИН ВЫБРАННЫЙ ФАЙЛ
// На настольных платформах есть путь, в браузере — только имя и содержимое.
class PickedAudio {
  const PickedAudio({required this.name, this.path, this.bytes});

  final String name;
  final String? path;
  final Uint8List? bytes;
}

// ХРАНИЛИЩЕ МУЗЫКИ
// Отвечает за то, где лежат файлы: папка на диске или IndexedDB в браузере.
// Всё остальное (избранное, плейлисты, настройки) живёт в MusicLibrary.
abstract class AudioStore {
  // Можно ли выбрать папку (в браузере — нельзя).
  bool get supportsFolder;

  // Что показывать в настройках вместо пути.
  String get storageLabel;

  Future<String> defaultFolder();

  // Папки устройства, которые библиотека читает сама, без выбора
  // пользователем. На Android это Download и Music, на остальных — пусто.
  List<String> get deviceFolders => const [];

  bool get scansDevice => deviceFolders.isNotEmpty;

  // Прочитать всё, что уже лежит в хранилище.
  Future<List<Track>> load(String folder);

  // Прочитать музыку из папок устройства. Платформы без автосканирования
  // возвращают пустой список.
  Future<List<Track>> loadDevice() async => const [];

  // Отпечаток папок устройства: по нему библиотека понимает, что появился
  // новый файл, и перечитывает список. Пустая строка — следить не за чем.
  Future<String> deviceSignature() async => '';

  // Сохранить выбранные файлы и вернуть добавленные треки.
  Future<List<Track>> store(List<PickedAudio> files, String folder);

  // Разложить встроенные примеры по папке, не перезаписывая одноимённые
  // файлы. Возвращает число реально созданных файлов. На платформах без
  // папки (браузер) ничего не делает.
  Future<int> seedSamples(String folder, List<PickedAudio> files);

  // Перенести музыку из одной папки в другую: файлы копируются, а затем
  // удаляются из старой папки. Одноимённые файлы не перезаписываются.
  Future<void> moveAll(String from, String to);

  Future<void> remove(Track track);
}

// Форматы, которые умеет проигрывать audioplayers на всех платформах.
const Set<String> audioExtensions = {
  'mp3',
  'wav',
  'm4a',
  'aac',
  'flac',
  'ogg',
  'opus',
};

bool isAudioFile(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return audioExtensions.contains(name.substring(dot + 1).toLowerCase());
}
