import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:verve/library/audio_store.dart';
import 'package:verve/music_library.dart';
import 'package:verve/track.dart';

// Поддельное хранилище: папки и файлы живут в памяти, поэтому тест
// проверяет логику библиотеки, не трогая настоящий диск.
class FakeStore extends AudioStore {
  final Map<String, List<Track>> folders = <String, List<Track>>{};
  final List<String> moves = <String>[];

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
    moves.add("$from->$to");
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

  // Удобно положить файлы в папку до создания библиотеки.
  void seed(String folder, List<String> names) {
    final list = folders.putIfAbsent(folder, () => <Track>[]);
    for (final name in names) {
      list.add(_track(folder, name));
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('библиотека начинается со встроенных треков', () async {
    final store = FakeStore()..seed("/music", ["Artist - Song.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    expect(library.tracks.length, Track.builtIn.length + 1);
    expect(library.userTracks.single.title, "Song");
    expect(library.userTracks.single.artist, "Artist");
    expect(library.folder, "/music");
  });

  test('добавление файлов не дублирует существующие', () async {
    final store = FakeStore();
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    final added = await library.addPicked([
      const PickedAudio(name: "One - First.mp3"),
      const PickedAudio(name: "Two - Second.mp3"),
    ]);
    expect(added, 2);
    expect(library.userTracks.length, 2);
    expect(library.tracks.first.title, "First");
  });

  test('избранное сохраняется между запусками', () async {
    final store = FakeStore()..seed("/music", ["A - Track.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    final track = library.userTracks.single;
    library.toggleFavorite(track);
    expect(library.isFavorite(track), isTrue);
    expect(library.favoriteTracks.single.id, track.id);

    // Новый объект читает те же сохранённые настройки.
    final second = MusicLibrary(store: store, seedBuiltInSamples: false);
    await second.init();
    expect(second.favoriteTracks.single.id, track.id);

    second.toggleFavorite(second.userTracks.single);
    expect(second.favoriteCount, 0);
  });

  test('плейлист хранит порядок и переживает перезапуск', () async {
    final store = FakeStore()..seed("/music", ["A - One.mp3", "B - Two.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    final playlist = library.createPlaylist("Дорога");
    final tracks = library.userTracks;
    library.addToPlaylist(playlist, tracks[1]);
    library.addToPlaylist(playlist, tracks[0]);
    // Повторное добавление ничего не меняет.
    expect(library.addToPlaylist(playlist, tracks[0]), isFalse);
    expect(library.tracksOf(playlist).map((t) => t.title), ["Two", "One"]);

    final second = MusicLibrary(store: store, seedBuiltInSamples: false);
    await second.init();
    final restored = second.playlists.single;
    expect(restored.name, "Дорога");
    expect(second.tracksOf(restored).map((t) => t.title), ["Two", "One"]);

    second.renamePlaylist(restored, "Вечер");
    expect(second.playlists.single.name, "Вечер");
    second.removeFromPlaylist(
      restored,
      restored.trackIds.isEmpty
          ? second.userTracks.first
          : second.userTracks.firstWhere(
              (t) => t.id == restored.trackIds.first,
            ),
    );
    expect(restored.trackIds.length, 1);
  });

  test('поиск ищет по названию, исполнителю и имени файла', () async {
    final store = FakeStore()
      ..seed("/music", ["Night Runner - Neon Drive.mp3", "Zed - Comet.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    expect(library.search("neon").single.title, "Neon Drive");
    expect(library.search("ZED").single.title, "Comet");
    expect(library.search("comet.mp3").single.artist, "Zed");
    expect(library.search("  "), isEmpty);
    expect(library.search("zzz"), isEmpty);
  });

  test('удаление трека чистит избранное и плейлисты', () async {
    final store = FakeStore()..seed("/music", ["A - One.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    final track = library.userTracks.single;
    library.toggleFavorite(track);
    final playlist = library.createPlaylist("Список");
    library.addToPlaylist(playlist, track);

    await library.removeTrack(track);
    expect(library.userTracks, isEmpty);
    expect(library.favoriteCount, 0);
    expect(playlist.trackIds, isEmpty);
  });

  test('смена папки с переносом сохраняет избранное и плейлисты', () async {
    final store = FakeStore()..seed("/music", ["A - One.mp3", "B - Two.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    final one = library.userTracks.firstWhere((t) => t.title == "One");
    final two = library.userTracks.firstWhere((t) => t.title == "Two");
    library.toggleFavorite(one);
    final playlist = library.createPlaylist("Список");
    library.addToPlaylist(playlist, two);
    final oldIds = {one.id, two.id};

    await library.changeFolder("/new", moveFiles: true);

    expect(store.moves, ["/music->/new"]);
    expect(library.folder, "/new");
    expect(library.userTracks.length, 2);
    // id изменились вместе с путём…
    expect(
      library.userTracks.map((t) => t.id).toSet().intersection(oldIds),
      isEmpty,
    );
    // …но избранное и плейлист указывают на те же файлы.
    expect(library.favoriteTracks.single.title, "One");
    expect(library.tracksOf(playlist).single.title, "Two");
    expect(library.error, isNull);
  });

  test('смена папки без переноса только меняет путь', () async {
    final store = FakeStore()..seed("/music", ["A - One.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();
    library.toggleFavorite(library.userTracks.single);

    await library.changeFolder("/other", moveFiles: false);

    expect(store.moves, isEmpty);
    expect(library.folder, "/other");
    // Старые файлы остались в прежней папке, поэтому библиотека пуста.
    expect(library.userTracks, isEmpty);
  });

  test('ручная правка названия и автора переживает перезапуск', () async {
    final store = FakeStore()..seed("/music", ["Rise up.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    final track = library.userTracks.single;
    expect(track.artist, "Неизвестный исполнитель");

    library.updateTrackInfo(track, title: "Rise Up", artist: "Andra Day");
    expect(library.userTracks.single.title, "Rise Up");
    expect(library.userTracks.single.artist, "Andra Day");
    expect(library.hasCustomInfo(track), isTrue);
    // Поиск тоже видит новое имя.
    expect(library.search("andra").single.id, track.id);

    final second = MusicLibrary(store: store, seedBuiltInSamples: false);
    await second.init();
    expect(second.userTracks.single.artist, "Andra Day");

    // Пустые поля возвращают значение из имени файла.
    second.updateTrackInfo(second.userTracks.single, title: "", artist: "");
    expect(second.userTracks.single.title, "Rise up");
    expect(second.userTracks.single.artist, "Неизвестный исполнитель");
    expect(second.hasCustomInfo(second.userTracks.single), isFalse);
  });

  test('правка переезжает вместе с файлом при смене папки', () async {
    final store = FakeStore()..seed("/music", ["A - One.mp3"]);
    final library = MusicLibrary(store: store, seedBuiltInSamples: false);
    await library.init();

    library.updateTrackInfo(
      library.userTracks.single,
      title: "Правильное название",
      artist: "Правильный автор",
    );
    await library.changeFolder("/new", moveFiles: true);

    expect(library.userTracks.single.title, "Правильное название");
    expect(library.userTracks.single.artist, "Правильный автор");

    final second = MusicLibrary(store: store, seedBuiltInSamples: false);
    await second.init();
    expect(second.userTracks.single.title, "Правильное название");
  });
}
