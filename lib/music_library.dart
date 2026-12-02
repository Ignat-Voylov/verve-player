import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'library/audio_store.dart';
import 'library/cover_store.dart';
import 'library/playlist.dart';
import 'l10n.dart';
import 'track.dart';

// МУЗЫКАЛЬНАЯ БИБЛИОТЕКА
// Один объект на всё приложение: треки, избранное, плейлисты и папка,
// в которой лежит музыка. Треки на диске не дублируются в настройках —
// библиотека каждый раз читает папку, а в памяти хранит только избранное
// и плейлисты (они привязаны к устойчивым id).
class MusicLibrary extends ChangeNotifier {
  MusicLibrary({
    AudioStore? store,
    CoverStore? covers,
    this.seedBuiltInSamples = true,
  }) : _store = store ?? createAudioStore(),
       _coversStore = covers ?? coverStore;

  static const String _keyFolder = 'music.folder';
  static const String _keyFavorites = 'music.favorites';
  static const String _keyPlaylists = 'music.playlists';
  static const String _keyInfo = 'music.info';
  static const String _keyCovers = 'music.covers';
  static const String _keySamples = 'music.samples';

  final AudioStore _store;
  final CoverStore _coversStore;

  // Класть ли встроенные примеры в папку при первом запуске. В тестах
  // выключается: там своя папка в памяти и настоящие ассеты не нужны.
  final bool seedBuiltInSamples;
  // Сырые треки: название и автор из тегов или имени файла.
  final List<Track> _tracks = List<Track>.of(Track.builtIn);
  final Set<String> _favorites = <String>{};
  final List<Playlist> _playlists = <Playlist>[];
  // Ручные правки «название и автор» по id: важнее тегов и имени файла.
  final Map<String, _TrackInfo> _info = <String, _TrackInfo>{};
  // Выбранные обложки по id. Нет записи — трек получает встроенную
  // случайную картинку (defaultCoverFor), поэтому новые треки сразу
  // выглядят законченными.
  final Map<String, String> _covers = <String, String>{};

  SharedPreferences? _prefs;
  String _folder = '';
  bool _ready = false;
  bool _busy = false;
  String? _error;
  // Примеры уже лежат в папке: встроенные копии в списке больше не нужны.
  bool _samplesOnDisk = false;
  // Автосканирование папок телефона: таймер и отпечаток последнего прохода.
  Timer? _watchTimer;
  String _deviceSignature = '';
  // null — ещё не спрашивали; false — пользователь не дал доступ.
  bool? _deviceAccess;

  List<Track> get tracks =>
      List.unmodifiable([for (final track in _tracks) _withInfo(track)]);
  bool get isReady => _ready;
  bool get busy => _busy;
  String? get error => _error;
  String get folder => _folder;
  bool get supportsFolder => _store.supportsFolder;
  String get storageLabel => _store.storageLabel;
  // Папки телефона, которые читаются автоматически (Download, Music).
  bool get scansDevice => _store.scansDevice;
  List<String> get deviceFolders => _store.deviceFolders;
  bool get deviceAccessDenied => scansDevice && _deviceAccess == false;
  // Что показывать как источник музыки: папки телефона или путь на диске.
  String get storageDisplay {
    if (scansDevice) {
      return deviceFolders
          .map((folder) => folder.split('/').last)
          .join(' + ');
    }
    return supportsFolder ? _folder : storageLabel;
  }
  List<Playlist> get playlists => List.unmodifiable(_playlists);

  List<Track> get userTracks =>
      tracks.where((track) => !track.isBuiltIn).toList();

  List<Track> get favoriteTracks =>
      tracks.where((track) => _favorites.contains(track.id)).toList();

  bool isFavorite(Track track) => _favorites.contains(track.id);

  int get favoriteCount => _favorites.length;

  Playlist? playlistById(String id) {
    for (final playlist in _playlists) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  List<Track> tracksOf(Playlist playlist) {
    final result = <Track>[];
    for (final id in playlist.trackIds) {
      for (final track in _tracks) {
        if (track.id == id) {
          result.add(_withInfo(track));
          break;
        }
      }
    }
    return result;
  }

  Future<void> init() async {
    if (_ready) return;
    _prefs = await SharedPreferences.getInstance();
    _folder = _prefs?.getString(_keyFolder) ?? await _store.defaultFolder();
    final favorites = _prefs?.getStringList(_keyFavorites) ?? const <String>[];
    _favorites
      ..clear()
      ..addAll(favorites);
    _playlists
      ..clear()
      ..addAll(_decodePlaylists(_prefs?.getString(_keyPlaylists)));
    _info
      ..clear()
      ..addAll(_decodeInfo(_prefs?.getString(_keyInfo)));
    _covers
      ..clear()
      ..addAll(_decodeCovers(_prefs?.getString(_keyCovers)));
    _samplesOnDisk = _prefs?.getBool(_keySamples) ?? false;
    await _reload();
    if (seedBuiltInSamples && !_samplesOnDisk && _store.supportsFolder) {
      await _seedBuiltInSamples();
    }
    if (_store.scansDevice) {
      _deviceSignature = await _store.deviceSignature();
    }
    _ready = true;
    notifyListeners();
  }

  // Доступ к музыке на телефоне выдан или отозван. При первом разрешении
  // сразу перечитываем Download и Music, чтобы треки появились без
  // перезапуска приложения.
  void setDeviceAccess(bool granted) {
    final changed = _deviceAccess != granted;
    _deviceAccess = granted;
    if (granted && changed) {
      unawaited(refreshIfDeviceChanged(force: true));
    } else if (changed) {
      notifyListeners();
    }
  }

  // Следим за папками телефона, пока приложение открыто: новый файл в
  // Download появляется в библиотеке сам, без кнопки «Обновить».
  Future<void> startAutoRefresh() async {
    if (!_store.scansDevice) return;
    _watchTimer ??= Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(refreshIfDeviceChanged());
    });
    await refreshIfDeviceChanged();
  }

  // В фоне не тратим батарею на обход папок: таймер выключается, пока
  // приложение не на экране.
  void pauseAutoRefresh() {
    _watchTimer?.cancel();
    _watchTimer = null;
  }

  Future<void> refreshIfDeviceChanged({bool force = false}) async {
    if (!_ready || _busy || !_store.scansDevice) return;
    final signature = await _store.deviceSignature();
    if (!force && signature == _deviceSignature) return;
    await refresh();
    _deviceSignature = signature;
  }

  // Однократно раскладываем четыре встроенных примера по музыкальной папке.
  // После этого это обычные файлы: их можно переименовать, перенести или
  // удалить, а метка «встроенный» в списке больше не появляется.
  Future<void> _seedBuiltInSamples() async {
    try {
      final existing = <String?>{
        for (final track in _tracks)
          if (!track.isBuiltIn) track.fileName,
      };
      final missing = [
        for (final track in Track.builtIn)
          if (!existing.contains(track.fileName)) track,
      ];
      if (missing.isNotEmpty) {
        final files = <PickedAudio>[];
        for (final track in missing) {
          final data = await rootBundle.load('assets/${track.location}');
          files.add(
            PickedAudio(
              name: track.fileName!,
              bytes: data.buffer.asUint8List(),
            ),
          );
        }
        await _store.seedSamples(_folder, files);
      }
      // Сначала проверяем, что все четыре файла действительно лежат в
      // папке: если запись не удалась, встроенные треки должны остаться.
      await _reload();
      final onDisk = <String?>{
        for (final track in _tracks)
          if (!track.isBuiltIn) track.fileName,
      };
      final complete = Track.builtIn.every(
        (track) => onDisk.contains(track.fileName),
      );
      if (!complete) return;
      _samplesOnDisk = true;
      await _prefs?.setBool(_keySamples, true);
      await _reload();
    } catch (_) {
      // Ассеты недоступны или папка только для чтения — оставляем
      // встроенные треки, приложение продолжает работать как раньше.
    }
  }

  // Перечитать папку: файлы могли добавить или удалить снаружи.
  Future<void> refresh() async {
    if (!_ready || _busy) return;
    _busy = true;
    notifyListeners();
    try {
      await _reload();
      _error = null;
    } catch (_) {
      _error = L10n.t(
        "Не удалось прочитать папку с музыкой",
        "Could not read the music folder",
      );
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _reload() async {
    final stored = await _store.load(_folder);
    final device = await _store.loadDevice();
    _replaceStored(_mergeStored(stored, device));
  }

  // Папка библиотеки и папки телефона могут пересекаться: один и тот же
  // файл не должен попасть в список дважды. Приоритет у выбранной папки.
  List<Track> _mergeStored(List<Track> stored, List<Track> device) {
    final byId = <String, Track>{};
    for (final track in device) {
      byId[track.id] = track;
    }
    for (final track in stored) {
      byId[track.id] = track;
    }
    return byId.values.toList()
      ..sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
  }

  void _replaceStored(List<Track> stored) {
    _tracks.removeWhere((track) => !track.isBuiltIn);
    // Когда примеры уже скопированы в папку, показываем только файлы:
    // иначе каждый трек был бы в списке дважды.
    if (_samplesOnDisk) _tracks.removeWhere((track) => track.isBuiltIn);
    _tracks.insertAll(0, stored);
  }

  // ДОБАВЛЕНИЕ МУЗЫКИ
  // Открывает системный выбор файлов. В браузере файлы приходят байтами,
  // на диске — путями; дальше всё решает хранилище.
  Future<int> pickAndAdd() async {
    if (!_ready || _busy) return 0;
    final files = await FilePicker.pickFiles(
      dialogTitle: L10n.t("Добавить музыку", "Add music"),
      type: FileType.custom,
      allowedExtensions: (audioExtensions.toList()..sort()),
    );
    if (files.isEmpty) return 0;
    final picked = <PickedAudio>[];
    for (final file in files) {
      if (!isAudioFile(file.name)) continue;
      final path = file.path;
      if (path != null) {
        picked.add(PickedAudio(name: file.name, path: path));
      } else {
        picked.add(
          PickedAudio(name: file.name, bytes: await file.readAsBytes()),
        );
      }
    }
    return addPicked(picked);
  }

  // Файлы, брошенные в окно (перетаскивание). В браузере у них нет пути,
  // поэтому передаются байты.
  Future<int> addPicked(List<PickedAudio> files) async {
    if (files.isEmpty || _busy || !_ready) return 0;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final added = await _store.store(files, _folder);
      var insertAt = 0;
      for (final track in added) {
        final index = _tracks.indexWhere((item) => item.id == track.id);
        if (index >= 0) {
          _tracks[index] = track;
        } else {
          _tracks.insert(insertAt, track);
          insertAt++;
        }
      }
      return added.length;
    } catch (_) {
      _error = L10n.t("Не удалось добавить музыку", "Could not add music");
      return 0;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> removeTrack(Track track) async {
    if (track.isBuiltIn) return;
    _busy = true;
    notifyListeners();
    try {
      await _store.remove(track);
      _tracks.removeWhere((item) => item.id == track.id);
      _favorites.remove(track.id);
      _info.remove(track.id);
      final cover = _covers.remove(track.id);
      await _coversStore.remove(cover);
      for (final playlist in _playlists) {
        playlist.trackIds.remove(track.id);
      }
      _saveMeta();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // ИЗБРАННОЕ
  void toggleFavorite(Track track) {
    if (!_favorites.remove(track.id)) _favorites.add(track.id);
    _saveMeta();
    notifyListeners();
  }

  // РУЧНЫЕ ПРАВКИ НАЗВАНИЯ И АВТОРА
  // Бывает, что в имени файла автор и название перепутаны местами, а тегов
  // нет — тогда пользователь правит вручную. Пустое поле возвращает
  // значение из тегов/имени файла.
  void updateTrackInfo(
    Track track, {
    required String title,
    required String artist,
  }) {
    final next = _TrackInfo(
      title: title.trim().isEmpty ? null : title.trim(),
      artist: artist.trim().isEmpty ? null : artist.trim(),
    );
    if (next.isEmpty) {
      _info.remove(track.id);
    } else {
      _info[track.id] = next;
    }
    _saveMeta();
    notifyListeners();
  }

  bool hasCustomInfo(Track track) => _info.containsKey(track.id);

  // ОБЛОЖКА ТРЕКА
  // Своя картинка сохраняется в отдельном хранилище (файл на диске или
  // data-ссылка в браузере), а в настройках остаётся только ключ.
  Future<void> updateTrackCover(
    Track track, {
    required String fileName,
    required Uint8List bytes,
  }) async {
    final old = _covers[track.id];
    final key = await _coversStore.save(track.id, fileName, bytes);
    _covers[track.id] = key;
    _saveMeta();
    notifyListeners();
    if (old != null && old != key) await _coversStore.remove(old);
  }

  // «Случайная»: следующая встроенная картинка, не та, что сейчас.
  // Запоминаем её как выбранную, чтобы при повторном нажатии она менялась.
  Future<void> setRandomCover(Track track) async {
    final old = _covers[track.id];
    final current = old ?? defaultCoverFor(track.fileName ?? track.id);
    await setCoverKey(track, pickRandomCoverKey(except: current));
  }

  // Готовый ключ обложки (например, выбранный в редакторе встроенный
  // вариант). Старый пользовательский файл при замене удаляется.
  Future<void> setCoverKey(Track track, String key) async {
    final old = _covers[track.id];
    if (old == key) return;
    _covers[track.id] = key;
    _saveMeta();
    notifyListeners();
    if (old != null) await _coversStore.remove(old);
  }

  bool hasCustomCover(Track track) => _covers.containsKey(track.id);

  Track _withInfo(Track track) {
    final info = _info[track.id];
    // Имя файла устойчивее пути: при смене музыкальной папки обложка
    // не должна «переодеваться» вместе с id.
    final fallback = defaultCoverFor(track.fileName ?? track.id);
    return track.copyWith(
      title: info?.title,
      artist: info?.artist,
      cover: _covers[track.id] ?? fallback,
      customCover: _covers.containsKey(track.id),
    );
  }

  // ПЛЕЙЛИСТЫ
  Playlist createPlaylist(String name) {
    final playlist = Playlist(
      id: "pl:${DateTime.now().microsecondsSinceEpoch}",
      name: name.trim().isEmpty
          ? L10n.t("Новый плейлист", "New playlist")
          : name.trim(),
    );
    _playlists.add(playlist);
    _saveMeta();
    notifyListeners();
    return playlist;
  }

  bool addToPlaylist(Playlist playlist, Track track) {
    if (playlist.contains(track.id)) return false;
    playlist.add(track.id);
    _saveMeta();
    notifyListeners();
    return true;
  }

  void removeFromPlaylist(Playlist playlist, Track track) {
    playlist.trackIds.remove(track.id);
    _saveMeta();
    notifyListeners();
  }

  void renamePlaylist(Playlist playlist, String name) {
    final next = name.trim();
    if (next.isEmpty || next == playlist.name) return;
    playlist.name = next;
    _saveMeta();
    notifyListeners();
  }

  void deletePlaylist(Playlist playlist) {
    _playlists.removeWhere((item) => item.id == playlist.id);
    _saveMeta();
    notifyListeners();
  }

  // СМЕНА ПАПКИ
  // moveFiles == true — файлы переносятся: копируются в новую папку и
  // удаляются из старой. moveFiles == false — просто запоминаем новый путь:
  // старые файлы остаются где лежали, новые будут сохраняться уже туда.
  Future<void> changeFolder(String folder, {required bool moveFiles}) async {
    final next = folder.trim();
    if (next.isEmpty || next == _folder) return;
    final before = userTracks;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      if (moveFiles && _folder.isNotEmpty) {
        await _store.moveAll(_folder, next);
      }
      _folder = next;
      await _prefs?.setString(_keyFolder, next);
      final stored = await _store.load(next);
      _replaceStored(stored);
      // Пути изменились — переносим избранное и плейлисты на новые id.
      _remapIds(before, stored);
      _saveMeta();
    } catch (_) {
      _error = L10n.t(
        "Не удалось сменить папку",
        "Could not change the folder",
      );
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _remapIds(List<Track> before, List<Track> after) {
    final byName = <String, String>{};
    for (final track in after) {
      final name = track.fileName;
      if (name != null) byName.putIfAbsent(name, () => track.id);
    }
    final map = <String, String>{};
    for (final track in before) {
      final name = track.fileName;
      if (name == null) continue;
      final newId = byName[name];
      if (newId != null && newId != track.id) map[track.id] = newId;
    }
    if (map.isEmpty) return;
    final favorites = _favorites.map((id) => map[id] ?? id).toSet();
    _favorites
      ..clear()
      ..addAll(favorites);
    for (final playlist in _playlists) {
      final next = playlist.trackIds.map((id) => map[id] ?? id).toList();
      playlist.trackIds
        ..clear()
        ..addAll(next);
    }
    final info = <String, _TrackInfo>{};
    for (final entry in _info.entries) {
      info[map[entry.key] ?? entry.key] = entry.value;
    }
    _info
      ..clear()
      ..addAll(info);
    final covers = <String, String>{};
    for (final entry in _covers.entries) {
      covers[map[entry.key] ?? entry.key] = entry.value;
    }
    _covers
      ..clear()
      ..addAll(covers);
  }

  // ПОИСК
  List<Track> search(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return tracks
        .where(
          (track) =>
              track.title.toLowerCase().contains(q) ||
              track.artist.toLowerCase().contains(q) ||
              (track.fileName?.toLowerCase().contains(q) ?? false),
        )
        .toList();
  }

  // СОХРАНЕНИЕ
  void _saveMeta() {
    final prefs = _prefs;
    if (prefs == null) return;
    prefs.setStringList(_keyFavorites, _favorites.toList());
    prefs.setString(
      _keyPlaylists,
      jsonEncode([for (final playlist in _playlists) playlist.toJson()]),
    );
    prefs.setString(_keyFolder, _folder);
    prefs.setString(
      _keyInfo,
      jsonEncode({
        for (final entry in _info.entries) entry.key: entry.value.toJson(),
      }),
    );
    prefs.setString(_keyCovers, jsonEncode(_covers));
  }

  Map<String, _TrackInfo> _decodeInfo(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const {};
      final result = <String, _TrackInfo>{};
      data.forEach((key, value) {
        final info = _TrackInfo.fromJson(value);
        if (key is String && info != null && !info.isEmpty) {
          result[key] = info;
        }
      });
      return result;
    } catch (_) {
      return const {};
    }
  }

  Map<String, String> _decodeCovers(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return const {};
      final result = <String, String>{};
      data.forEach((key, value) {
        if (key is String && value is String && value.trim().isNotEmpty) {
          result[key] = value;
        }
      });
      return result;
    } catch (_) {
      return const {};
    }
  }

  List<Playlist> _decodePlaylists(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final data = jsonDecode(raw);
      if (data is! List) return const [];
      return data
          .map(Playlist.fromJson)
          .whereType<Playlist>()
          .toList(growable: true);
    } catch (_) {
      return const [];
    }
  }

  @override
  void dispose() {
    _watchTimer?.cancel();
    _watchTimer = null;
    super.dispose();
  }
}

// Ручная правка одного трека. Поля необязательные: пустое поле означает
// «взять из тегов или имени файла».
class _TrackInfo {
  const _TrackInfo({this.title, this.artist});

  final String? title;
  final String? artist;

  bool get isEmpty => title == null && artist == null;

  Map<String, Object?> toJson() => {
    if (title != null) 'title': title,
    if (artist != null) 'artist': artist,
  };

  static _TrackInfo? fromJson(Object? data) {
    if (data is! Map) return null;
    String? read(String key) {
      final value = data[key];
      if (value is! String) return null;
      final text = value.trim();
      return text.isEmpty ? null : text;
    }

    return _TrackInfo(title: read('title'), artist: read('artist'));
  }
}
