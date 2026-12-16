import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

// АУДИОДВИЖОК
// Плееру всё равно, кто именно играет файл. На телефоне и в браузере это
// audioplayers, на Windows — media_kit (libmpv), потому что только он умеет
// применять эквалайзер к звуку. Общий интерфейс держит контроллер плеера
// независимым от конкретной библиотеки.

enum AudioSourceKind { asset, file, url }

// Источник звука в терминах приложения, без типов аудиоплагина.
class AudioSourceRef {
  const AudioSourceRef(this.kind, this.location);

  final AudioSourceKind kind;
  final String location;
}

abstract class AudioEngine {
  Stream<Duration> get onDurationChanged;
  Stream<Duration> get onPositionChanged;
  Stream<void> get onPlayerComplete;

  Future<void> play(AudioSourceRef source);
  Future<void> setSource(AudioSourceRef source);
  Future<void> pause();
  Future<void> resume();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<Duration?> getCurrentPosition();
  Future<Duration?> getDuration();

  // Эквалайзер. Полосы в дБ, частоты фиксированы в AudioEngine.bands.
  // На платформах без встроенного движка это пустышка: Android применяет
  // эффект через системный мост отдельно.
  Future<void> setEqualizer(List<double> bands);

  Future<void> dispose();
}

// Пять полос повторяют шкалу в настройках: низ, низ-середина, середина,
// верх-середина и верх.
const List<int> audioEngineBands = [60, 250, 1000, 4000, 12000];

// Реализация на audioplayers: Android, iOS и веб. Эквалайзера здесь нет —
// его применяет системный мост Android или настройки Windows-движка выше.
class AudioplayersEngine implements AudioEngine {
  AudioplayersEngine() {
    // Плееры не просят системный фокус сами: во время кроссфейда два клиента
    // воевали бы за него, и входящий трек глушил уходящий. Фокус запрашивает
    // один раз Android-обвязка, когда начинается или заканчивается музыка.
    unawaited(_player.setAudioContext(_audioContext));
  }

  static final AudioContext _audioContext = AudioContextConfig(
    focus: AudioContextConfigFocus.mixWithOthers,
  ).build();

  final AudioPlayer _player = AudioPlayer();

  @override
  Stream<Duration> get onDurationChanged => _player.onDurationChanged;

  @override
  Stream<Duration> get onPositionChanged => _player.onPositionChanged;

  @override
  Stream<void> get onPlayerComplete => _player.onPlayerComplete;

  @override
  Future<void> play(AudioSourceRef source) =>
      _player.play(_source(source), ctx: _audioContext);

  @override
  Future<void> setSource(AudioSourceRef source) =>
      _player.setSource(_source(source));

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.resume();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<Duration?> getCurrentPosition() => _player.getCurrentPosition();

  @override
  Future<Duration?> getDuration() => _player.getDuration();

  @override
  Future<void> setEqualizer(List<double> bands) async {
    // На этих платформах эквалайзер живёт в системном мосте Android.
  }

  @override
  Future<void> dispose() => _player.dispose();

  Source _source(AudioSourceRef source) {
    switch (source.kind) {
      case AudioSourceKind.asset:
        return AssetSource(source.location);
      case AudioSourceKind.file:
        return DeviceFileSource(source.location);
      case AudioSourceKind.url:
        return UrlSource(source.location);
    }
  }
}
