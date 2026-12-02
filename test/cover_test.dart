import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verve/library/audio_store.dart';
import 'package:verve/library/cover_store.dart';
import 'package:verve/music_library.dart';
import 'package:verve/track.dart';

// Поддельное хранилище аудио: один трек, чтобы проверить обложки.
class _FakeAudio extends AudioStore {
  final Map<String, List<Track>> folders = <String, List<Track>>{};

  @override
  bool get supportsFolder => true;

  @override
  String get storageLabel => "Тест";

  @override
  Future<String> defaultFolder() async => "/music";

  @override
  Future<List<Track>> load(String folder) async =>
      List<Track>.of(folders[folder] ?? const <Track>[]);

  @override
  Future<List<Track>> store(List<PickedAudio> files, String folder) async {
    final list = folders.putIfAbsent(folder, () => <Track>[]);
    final added = <Track>[];
    for (final file in files) {
      final track = _track(folder, file.name);
      list.add(track);
      added.add(track);
    }
    return added;
  }

  @override
  Future<int> seedSamples(String folder, List<PickedAudio> files) async => 0;

  @override
  Future<void> moveAll(String from, String to) async {
    final target = folders.putIfAbsent(to, () => <Track>[]);
    for (final track in folders[from] ?? const <Track>[]) {
      target.add(_track(to, track.fileName!));
    }
  }

  @override
  Future<void> remove(Track track) async {
    for (final list in folders.values) {
      list.removeWhere((item) => item.id == track.id);
    }
  }

  Track _track(String folder, String name) => Track.fromFileName(
    id: "file:${folder.toLowerCase()}/$name",
    fileName: name,
    origin: TrackOrigin.file,
    location: "$folder/$name",
  );

  void seed(String folder, List<String> names) {
    final list = folders.putIfAbsent(folder, () => <Track>[]);
    for (final name in names) {
      list.add(_track(folder, name));
    }
  }
}

// Поддельное хранилище обложек: байты живут в памяти.
class _FakeCovers implements CoverStore {
  final Map<String, Uint8List> saved = <String, Uint8List>{};
  int _counter = 0;

  @override
  bool get supportsFiles => true;

  @override
  Future<String> save(String trackId, String fileName, Uint8List bytes) async {
    final key = "file:test/${_counter++}_$fileName";
    saved[key] = bytes;
    return key;
  }

  @override
  Future<Uint8List?> loadBytes(String key) async => saved[key];

  @override
  ImageProvider? provider(String key) => null;

  @override
  Future<void> remove(String? key) async {
    if (key != null) saved.remove(key);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('у каждого трека есть встроенная обложка, выбор стабилен', () {
    final keys = <String>{};
    for (var i = 0; i < 50; i++) {
      final key = defaultCoverFor("file:/music/track$i.mp3");
      expect(key, startsWith("asset:"));
      expect(defaultCoverAssets, contains(key.substring(6)));
      keys.add(key);
    }
    // Хэш распределяет треки по всем трём картинкам.
    expect(keys.length, 3);
    expect(defaultCoverFor("same"), defaultCoverFor("same"));
  });

  test('новая музыка получает случайную встроенную обложку', () async {
    final audio = _FakeAudio();
    final library = MusicLibrary(
      store: audio,
      covers: _FakeCovers(),
      seedBuiltInSamples: false,
    );
    await library.init();

    final added = await library.addPicked([
      const PickedAudio(name: "A - One.mp3"),
      const PickedAudio(name: "B - Two.mp3"),
    ]);
    expect(added, 2);
    for (final track in library.tracks) {
      expect(track.cover, isNotNull);
      expect(track.cover, startsWith("asset:"));
    }
  });

  test('своя обложка сохраняется, переезжает с папкой и удаляется', () async {
    final audio = _FakeAudio()..seed("/music", ["A - One.mp3"]);
    final covers = _FakeCovers();
    final library = MusicLibrary(
      store: audio,
      covers: covers,
      seedBuiltInSamples: false,
    );
    await library.init();

    final track = library.userTracks.single;
    final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
    await library.updateTrackCover(track, fileName: "cover.gif", bytes: bytes);

    final key = library.userTracks.single.cover!;
    expect(key, startsWith("file:"));
    expect(covers.saved[key], bytes);
    expect(library.hasCustomCover(library.userTracks.single), isTrue);

    // Перезапуск: ключ читается из настроек.
    final second = MusicLibrary(
      store: audio,
      covers: covers,
      seedBuiltInSamples: false,
    );
    await second.init();
    expect(second.userTracks.single.cover, key);

    // Смена папки переносит обложку на новый id.
    await second.changeFolder("/new", moveFiles: true);
    expect(second.userTracks.single.cover, key);

    // Удаление трека чистит и файл обложки.
    await second.removeTrack(second.userTracks.single);
    expect(covers.saved.containsKey(key), isFalse);
  });

  test('«Случайная» меняет картинку и запоминается', () async {
    final audio = _FakeAudio()..seed("/music", ["A - One.mp3"]);
    final covers = _FakeCovers();
    final library = MusicLibrary(
      store: audio,
      covers: covers,
      seedBuiltInSamples: false,
    );
    await library.init();

    final before = library.userTracks.single.cover;
    await library.setRandomCover(library.userTracks.single);
    final after = library.userTracks.single.cover;
    expect(after, isNot(before));

    final second = MusicLibrary(
      store: audio,
      covers: covers,
      seedBuiltInSamples: false,
    );
    await second.init();
    expect(second.userTracks.single.cover, after);
  });

  test('встроенная обложка не меняется при смене папки', () async {
    final audio = _FakeAudio()..seed("/music", ["A - One.mp3"]);
    final covers = _FakeCovers();
    final library = MusicLibrary(
      store: audio,
      covers: covers,
      seedBuiltInSamples: false,
    );
    await library.init();

    final before = library.userTracks.single.cover;
    await library.changeFolder("/new", moveFiles: true);
    expect(library.userTracks.single.cover, before);
  });
}
