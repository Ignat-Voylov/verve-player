import 'dart:async';

import 'package:media_kit/media_kit.dart';

import 'audio_engine_base.dart';

// WINDOWS-ДВИЖОК
// media_kit работает поверх libmpv, у которого есть фильтр equalizer.
// Поэтому на компьютере полосы эквалайзера реально меняют звук, а не
// просто лежат в настройках. Телефон и браузер остаются на audioplayers.
class MediaKitEngine implements AudioEngine {
  MediaKitEngine() {
    _player = Player();
    _subs.add(
      _player.stream.duration.listen((duration) {
        // libmpv поначалу отдаёт нулевую длительность, пока не прочитал
        // заголовок файла. Нулевое значение не должно затирать известное.
        if (duration > Duration.zero) _duration.add(duration);
      }),
    );
    _subs.add(
      _player.stream.position.listen((position) {
        _position.add(position);
      }),
    );
    _subs.add(
      _player.stream.completed.listen((done) {
        if (done) _completed.add(null);
      }),
    );
  }

  late final Player _player;
  final List<StreamSubscription<dynamic>> _subs = [];

  final StreamController<Duration> _duration =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<void> _completed = StreamController<void>.broadcast();

  // Последние применённые полосы: новый трек открывается с тем же звуком.
  List<double> _bands = const [0, 0, 0, 0, 0];

  @override
  Stream<Duration> get onDurationChanged => _duration.stream;

  @override
  Stream<Duration> get onPositionChanged => _position.stream;

  @override
  Stream<void> get onPlayerComplete => _completed.stream;

  @override
  Future<void> play(AudioSourceRef source) async {
    await _player.open(_media(source), play: true);
    // af может сброситься при открытии нового файла — возвращаем полосы.
    await _applyEqualizer();
  }

  @override
  Future<void> setSource(AudioSourceRef source) async {
    await _player.open(_media(source), play: false);
    await _applyEqualizer();
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> resume() => _player.play();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume((volume * 100).clamp(0, 100).toDouble());

  @override
  Future<Duration?> getCurrentPosition() async => _player.state.position;

  @override
  Future<Duration?> getDuration() async {
    final value = _player.state.duration;
    return value > Duration.zero ? value : null;
  }

  @override
  Future<void> setEqualizer(List<double> bands) async {
    _bands = List<double>.of(bands);
    await _applyEqualizer();
  }

  // libmpv не знает фильтр equalizer напрямую, но умеет прогонять цепочку
  // FFmpeg через обёртку lavfi. Каждая полоса задаётся центром, добротностью
  // и усилением в дБ. Пустая цепочка снимает эффект полностью.
  //
  // Перед lavfi обязательно ставим format=floatp: фильтр equalizer работает
  // с плоским float, а в сборке libmpv нет фильтра aresample для неявного
  // преобразования. Без этого эквалайзер молча отключался бы на WAV/FLAC.
  Future<void> _applyEqualizer() async {
    final stages = <String>[];
    for (var i = 0; i < _bands.length && i < audioEngineBands.length; i++) {
      final gain = _bands[i];
      if (gain.abs() < 0.05) continue;
      stages.add(
        'equalizer=f=${audioEngineBands[i]}:t=q:w=1:g=${gain.toStringAsFixed(1)}',
      );
    }
    final chain = stages.isEmpty
        ? ''
        : 'format=floatp,lavfi=[${stages.join(',')}]';
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('af', chain);
      }
    } catch (_) {
      // Старая сборка libmpv могла не знать фильтр — звук просто останется
      // ровным, но воспроизведение не сломается.
    }
  }

  Media _media(AudioSourceRef source) {
    switch (source.kind) {
      case AudioSourceKind.asset:
        return Media('asset:///${source.location}');
      case AudioSourceKind.file:
        // mpv надёжнее открывает локальный файл как file:///C:/...
        return Media(Uri.file(source.location).toString());
      case AudioSourceKind.url:
        return Media(source.location);
    }
  }

  @override
  Future<void> dispose() async {
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _duration.close();
    await _position.close();
    await _completed.close();
    await _player.dispose();
  }
}
