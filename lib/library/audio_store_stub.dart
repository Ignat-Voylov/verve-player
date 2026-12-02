// Заглушка для платформ без диска и без браузера: библиотека работает
// только со встроенными примерами.
import '../l10n.dart';
import '../track.dart';
import 'audio_store_base.dart';

AudioStore createAudioStore() => StubAudioStore();

class StubAudioStore extends AudioStore {
  @override
  bool get supportsFolder => false;

  @override
  String get storageLabel => L10n.t("Недоступно", "Unavailable");

  @override
  Future<String> defaultFolder() async => "";

  @override
  Future<List<Track>> load(String folder) async => const [];

  @override
  Future<List<Track>> store(List<PickedAudio> files, String folder) async =>
      const [];

  @override
  Future<int> seedSamples(String folder, List<PickedAudio> files) async => 0;

  @override
  Future<void> moveAll(String from, String to) async {}

  @override
  Future<void> remove(Track track) async {}
}
