// Хранилище музыки на диске: папка, которую пользователь может сменить.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../l10n.dart';
import '../track.dart';
import 'audio_store_base.dart';
import 'track_meta.dart';

AudioStore createAudioStore() => IoAudioStore();

class IoAudioStore extends AudioStore {
  // Основные папки, куда телефон складывает скачанную музыку. Обходим их
  // рекурсивно: файлы часто лежат в подпапках вроде Download/Telegram.
  static const List<String> _androidDeviceFolders = [
    '/storage/emulated/0/Download',
    '/storage/emulated/0/Music',
  ];

  // Кэш тегов: путь + размер + время изменения. Периодическое сканирование
  // не должно заново читать заголовки всех файлов.
  final Map<String, TrackMeta> _metaCache = <String, TrackMeta>{};

  @override
  bool get supportsFolder => true;

  @override
  String get storageLabel => L10n.t("Папка на диске", "Folder on disk");

  @override
  List<String> get deviceFolders =>
      Platform.isAndroid ? _androidDeviceFolders : const [];

  @override
  Future<String> defaultFolder() async {
    final docs = await getApplicationDocumentsDirectory();
    return p.join(docs.path, 'Verve', 'Music');
  }

  @override
  Future<List<Track>> load(String folder) async {
    final dir = Directory(folder);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      return const [];
    }
    final tracks = <Track>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!isAudioFile(name)) continue;
      tracks.add(_trackFor(entity.path, name));
    }
    tracks.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return tracks;
  }

  // Музыка с телефона: Download и Music со всеми подпапками. Файлы, которые
  // ещё дописываются, пропускаем — они появятся на следующем проходе.
  @override
  Future<List<Track>> loadDevice() async {
    if (!Platform.isAndroid) return const [];
    final tracks = <Track>[];
    final seen = <String>{};
    for (final folder in deviceFolders) {
      final dir = Directory(folder);
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!isAudioFile(name) || _isPartialName(name)) continue;
          final normalized = p.normalize(entity.path);
          if (!seen.add(normalized.toLowerCase())) continue;
          final stat = await entity.stat();
          if (DateTime.now().difference(stat.modified) <
              const Duration(milliseconds: 1500)) {
            continue;
          }
          tracks.add(
            _trackForStat(
              normalized,
              name,
              size: stat.size,
              modified: stat.modified,
            ),
          );
        }
      } on FileSystemException {
        // Нет разрешения или папки — просто идём дальше.
      }
    }
    tracks.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return tracks;
  }

  // Отпечаток папок устройства. Считаем только аудиофайлы: количество,
  // суммарный размер и самый свежий mtime. Пока файл качается, меняется
  // размер, поэтому следующий проход заметит его после завершения.
  @override
  Future<String> deviceSignature() async {
    if (!Platform.isAndroid) return '';
    final parts = <String>[];
    for (final folder in deviceFolders) {
      final dir = Directory(folder);
      if (!await dir.exists()) {
        parts.add('$folder:0');
        continue;
      }
      var count = 0;
      var total = 0;
      var latest = 0;
      try {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final name = p.basename(entity.path);
          if (!isAudioFile(name) || _isPartialName(name)) continue;
          final stat = await entity.stat();
          count++;
          total += stat.size;
          final stamp = stat.modified.millisecondsSinceEpoch;
          if (stamp > latest) latest = stamp;
        }
      } on FileSystemException {
        // Папка недоступна — отпечаток остаётся нулевым.
      }
      parts.add('$folder:$count:$total:$latest');
    }
    return parts.join('|');
  }

  bool _isPartialName(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('.') ||
        lower.endsWith('.part') ||
        lower.endsWith('.crdownload') ||
        lower.endsWith('.tmp');
  }

  // Трек с кэшем тегов: повторное сканирование не перечитывает заголовки.
  Track _trackForStat(
    String path,
    String name, {
    required int size,
    required DateTime modified,
  }) {
    final key = '$path|$size|${modified.millisecondsSinceEpoch}';
    var meta = _metaCache[key];
    if (meta == null) {
      meta = _readMeta(path);
      // Кэш не должен расти бесконечно: старые ключи просто выбрасываем.
      if (_metaCache.length > 4000) _metaCache.clear();
      _metaCache[key] = meta;
    }
    return Track.fromFileName(
      id: "file:${path.toLowerCase()}",
      fileName: name,
      origin: TrackOrigin.file,
      location: path,
      title: meta.title,
      artist: meta.artist,
      duration: meta.duration,
      artwork: meta.artwork,
    );
  }

  @override
  Future<List<Track>> store(List<PickedAudio> files, String folder) async {
    final dir = Directory(folder);
    await dir.create(recursive: true);
    final added = <Track>[];
    for (final file in files) {
      try {
        if (file.path != null) {
          final source = File(file.path!);
          if (!await source.exists()) continue;
          // Файл уже лежит в папке библиотеки — просто показываем его.
          if (p.equals(p.dirname(source.path), p.normalize(folder))) {
            added.add(_trackFor(source.path, p.basename(source.path)));
            continue;
          }
          final target = await _freePath(folder, p.basename(source.path));
          await source.copy(target);
          added.add(_trackFor(target, p.basename(target)));
        } else if (file.bytes != null) {
          final target = await _freePath(folder, file.name);
          await File(target).writeAsBytes(file.bytes!, flush: true);
          added.add(_trackFor(target, p.basename(target)));
        }
      } on FileSystemException {
        // Один непрочитанный файл не должен ломать добавление остальных.
      }
    }
    return added;
  }

  @override
  Future<int> seedSamples(String folder, List<PickedAudio> files) async {
    final dir = Directory(folder);
    await dir.create(recursive: true);
    var added = 0;
    for (final file in files) {
      final bytes = file.bytes;
      if (bytes == null) continue;
      final target = p.join(folder, file.name);
      // Пользовательский файл с таким же именем важнее примера.
      if (await File(target).exists()) continue;
      try {
        await File(target).writeAsBytes(bytes, flush: true);
        added++;
      } on FileSystemException {
        // Не смогли записать один пример — остальные всё равно добавим.
      }
    }
    return added;
  }

  @override
  Future<void> moveAll(String from, String to) async {
    if (from.isEmpty || p.equals(p.normalize(from), p.normalize(to))) return;
    final source = Directory(from);
    if (!await source.exists()) return;
    await Directory(to).create(recursive: true);
    // Сначала собираем список: если новая папка лежит внутри старой, обход
    // не должен подхватывать файлы, которые мы сами туда только что скопировали.
    final files = <File>[];
    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File && isAudioFile(entity.path)) files.add(entity);
    }
    for (final file in files) {
      final relative = p.relative(file.path, from: from);
      final target = p.join(to, relative);
      // Файл уже лежит в новой папке (например, папка внутри старой) —
      // копировать и удалять его не нужно.
      if (p.equals(p.normalize(target), p.normalize(file.path))) continue;
      await Directory(p.dirname(target)).create(recursive: true);
      // Не перезаписываем одноимённый файл: источник остаётся на месте,
      // чтобы ничего не потерялось.
      if (await File(target).exists()) continue;
      try {
        await file.copy(target);
        // Удаляем оригинал только после успешного копирования. Если файл
        // занят или удаление запрещено, он просто останется в старой папке.
        try {
          await file.delete();
        } on FileSystemException {
          // Скопировали, но удалить не смогли — это не ошибка переноса.
        }
      } on FileSystemException {
        // Пропускаем файл, который не удалось скопировать.
      }
    }
  }

  @override
  Future<void> remove(Track track) async {
    if (track.origin != TrackOrigin.file) return;
    try {
      final file = File(track.location);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Файл уже удалён или занят — список всё равно обновим.
    }
  }

  Track _trackFor(String path, String name) {
    final normalized = p.normalize(path);
    final meta = _readMeta(normalized);
    return Track.fromFileName(
      id: "file:${normalized.toLowerCase()}",
      fileName: name,
      origin: TrackOrigin.file,
      location: normalized,
      title: meta.title,
      artist: meta.artist,
      duration: meta.duration,
      artwork: meta.artwork,
    );
  }

  // Теги читаем синхронно: это несколько килобайт заголовка на файл,
  // зато список треков сразу приходит с авторами и таймером.
  TrackMeta _readMeta(String path) {
    _FileByteSource? source;
    try {
      source = _FileByteSource(File(path));
      return readTrackMeta(source);
    } catch (_) {
      // Битый или занятый файл не должен ломать список.
      return TrackMeta.empty;
    } finally {
      source?.close();
    }
  }

  // Не перезаписываем одноимённый файл: «song.mp3» → «song (2).mp3».
  Future<String> _freePath(String folder, String name) async {
    final base = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    var candidate = p.join(folder, name);
    var counter = 2;
    while (await File(candidate).exists()) {
      candidate = p.join(folder, '$base ($counter)$ext');
      counter++;
    }
    return candidate;
  }
}

// Источник байтов поверх файла: парсер тегов читает только нужные куски,
// поэтому даже большой mp3 не загружается в память целиком.
class _FileByteSource implements ByteSource {
  _FileByteSource(File file) : _raf = file.openSync();

  final RandomAccessFile _raf;
  int? _length;

  @override
  int get length => _length ??= _raf.lengthSync();

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0) offset = 0;
    if (count <= 0 || offset >= length) return Uint8List(0);
    final end = math.min(offset + count, length);
    _raf.setPositionSync(offset);
    return _raf.readSync(end - offset);
  }

  void close() {
    try {
      _raf.closeSync();
    } on FileSystemException {
      // Файл уже закрыт — ничего страшного.
    }
  }
}
