import 'dart:async';
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_bridge.dart';
import 'cover_art.dart';
import 'l10n.dart';
import 'library/cover_store.dart';
import 'media_keys_stub.dart'
    if (dart.library.js_interop) 'media_keys_web.dart';
import 'music_library.dart';
import 'playback_order.dart';
import 'skins.dart';
import 'track.dart';
import 'widgets/sprite_sheet.dart';

// СОСТОЯНИЕ ВОСПРОИЗВЕДЕНИЯ
// Вынесено из экрана плеера: полноэкранный плеер и мини-плеер внизу меню
// читают один и тот же объект. Поэтому свёртка и раскрытие плеера не
// перезапускают трек и не теряют позицию.

// Подпись состояния хранится кодом, а не текстом: при смене языка она
// сразу читается на новом языке.
enum PlaybackStatus { ready, playing, paused, error }

class PlaybackController extends ChangeNotifier {
  PlaybackController({MusicLibrary? library})
    : _library = library,
      _queue = List<Track>.of(library?.tracks ?? Track.builtIn) {
    _library?.addListener(_onLibraryChanged);
    _durationSub = _player.onDurationChanged.listen((duration) {
      if (_disposed) return;
      _duration = duration;
      notifyListeners();
    });
    _positionSub = _player.onPositionChanged.listen((position) {
      // Пока бегунок под пальцем (или аудио догоняет перемотку), позицию
      // ведём по цели, иначе подпись времени дёргается назад.
      if (_disposed || _scrubbing || _seekPendingFor(position)) return;
      _position = position;
      notifyListeners();
    });
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (_disposed) return;
      // Бегунок под пальцем: трек «закончился» из-за перемотки в конец —
      // ждём, пока его отпустят, иначе перескочим сразу два трека.
      if (_scrubbing) return;
      playNext(automatic: true);
    });
    // Опрошиваем сам плеер: внешние кнопки (AirPods, медиа-клавиши) меняют
    // состояние HTML-аудио в обход audioplayers, поэтому о нём нужно узнавать самим.
    _syncTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _pollPlayer(),
    );
    // Системные медиакнопки: на вебе — через MediaSession (AirPods, клавиатура).
    installMediaKeys(
      onPlay: () {
        if (!_playing) togglePlay();
      },
      onPause: () {
        if (_playing) togglePlay();
      },
      onNext: playNext,
      onPrevious: playPrevious,
    );
    // Android: уведомление, экран блокировки и наушники управляют тем же
    // плеером через системную медиасессию.
    installAndroidMediaCommands(
      onPlay: () {
        if (!_playing) togglePlay();
      },
      onPause: () {
        if (_playing) togglePlay();
      },
      onNext: playNext,
      onPrevious: playPrevious,
      onSeekTo: seekToMilliseconds,
      onRepeat: cycleRepeat,
      onShuffle: toggleShuffle,
    );
    _loadImages();
    _loadCoverArt();
    // Скин меняется на лету: полоса перемотки и обложка тоже должны
    // перечитаться, иначе останутся от прошлой темы.
    SkinManager.instance.addListener(_onSkinChanged);
  }

  final AudioPlayer _player = AudioPlayer();

  // Библиотека, за которой следит плеер: если трек удалили или добавили,
  // очередь обновляется сама.
  final MusicLibrary? _library;
  List<Track> _queue;
  // Очередь совпадает с библиотекой (а не с плейлистом или поиском).
  bool _queueIsLibrary = true;

  int _index = 0;
  bool _playing = false;
  bool _loaded = false;
  bool _disposed = false;
  PlaybackStatus _status = PlaybackStatus.ready;
  double _volume = 1.0;
  // Случайный порядок и повтор по умолчанию выключены, как и просили.
  bool _shuffle = false;
  PlaybackRepeat _repeat = PlaybackRepeat.off;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;

  late final StreamSubscription<Duration> _durationSub;
  late final StreamSubscription<Duration> _positionSub;
  late final StreamSubscription<void> _completeSub;
  Timer? _syncTimer;

  Duration? _lastPolledPosition;
  int _advanceTicks = 0;
  int _stalledTicks = 0;
  bool _polling = false;
  // Время последнего локального клика (play/pause, смена трека). После него
  // позиция ещё пару тиков «доезжает», и по ней нельзя судить о состоянии.
  DateTime? _lastLocalAction;
  // Время последней перемотки: пока аудио догоняет новую позицию, не
  // перетираем подпись времени старым значением из плеера.
  DateTime? _lastSeekAction;
  DateTime _lastSeekSent = DateTime.fromMillisecondsSinceEpoch(0);
  // Пока бегунок под пальцем, «трек закончился» не переключает его.
  bool _scrubbing = false;

  // ТАЙМЕР СНА
  // По истечении просто ставим на паузу: позиция в треке сохраняется,
  // поэтому утром можно продолжить с того же места.
  Duration? _sleepTimer;
  DateTime? _sleepEndsAt;
  Timer? _sleepTick;

  // СОХРАНЕНИЕ СОСТОЯНИЯ
  // Телефон может выгрузить процесс из недавних приложений. Чтобы трек,
  // позиция, очередь и режимы не пропадали, пишем их в SharedPreferences.
  static const String _keyHasState = 'playback.hasState';
  static const String _keyQueue = 'playback.queue';
  static const String _keyQueueIsLibrary = 'playback.queueIsLibrary';
  static const String _keyIndex = 'playback.index';
  static const String _keyPosition = 'playback.positionMs';
  static const String _keyVolume = 'playback.volume';
  static const String _keyShuffle = 'playback.shuffle';
  static const String _keyRepeat = 'playback.repeat';

  bool _hasPlaybackState = false;
  Timer? _persistTimer;
  Timer? _mediaSyncTimer;
  // Обложка для уведомления: те же байты, что читает фон плеера.
  Uint8List? _mediaArtwork;

  ui.Image? _thumbImage;
  ui.Image? _emptyTrackImage;
  ui.Image? _filledTrackImage;
  CoverArt? _coverArt;
  // Номер последнего запроса обложки: при быстром переключении треков
  // старый кадр не должен перезаписать новый.
  int _coverRequest = 0;
  // Старые картинки после смены скина: уничтожаем при закрытии плеера.
  final List<ui.Image> _retiredImages = [];
  final List<CoverArt> _retiredCovers = [];

  Track get track =>
      _queue.isEmpty ? Track.empty : _queue[_index.clamp(0, _queue.length - 1)];
  int get trackIndex => _index;
  List<Track> get queue => List.unmodifiable(_queue);
  bool get hasTrack => _queue.isNotEmpty;
  bool get isPlaying => _playing;
  bool get isLoaded => _loaded;
  String get statusText => switch (_status) {
    PlaybackStatus.ready => L10n.t("Готов к воспроизведению", "Ready to play"),
    PlaybackStatus.playing => L10n.t("Сейчас играет", "Now playing"),
    PlaybackStatus.paused => L10n.t("На паузе", "Paused"),
    PlaybackStatus.error => L10n.t(
      "Ошибка: файл не найден",
      "Error: file not found",
    ),
  };
  double get volume => _volume;
  bool get shuffle => _shuffle;
  PlaybackRepeat get repeatMode => _repeat;
  bool get repeatOne => _repeat == PlaybackRepeat.one;
  bool get repeatEnabled => _repeat != PlaybackRepeat.off;
  Duration get duration => _duration;
  Duration get position => _position;
  CoverArt? get coverArt => _coverArt;
  ui.Image? get thumbImage => _thumbImage;
  ui.Image? get emptyTrackImage => _emptyTrackImage;
  ui.Image? get filledTrackImage => _filledTrackImage;

  // Доля проигранного 0..1 — для мини-полосы и индикаторов.
  double get progress {
    final total = _duration.inMilliseconds;
    if (total <= 0) return 0;
    return (_position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  // Таймер сна: null — выключен.
  Duration? get sleepTimer => _sleepTimer;

  // Сколько осталось до паузы; null — таймер не запущен.
  Duration? get sleepRemaining {
    final end = _sleepEndsAt;
    if (end == null) return null;
    final left = end.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  // Каждое изменение состояния (трек, пауза, громкость, перемотка) нужно
  // сохранить на диск и, на Android, показать в системной медиасессии.
  // Делаем это с задержкой: позиция тикает 10 раз в секунду, а писать
  // в SharedPreferences и дёргать уведомление так часто не нужно.
  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
    _schedulePersist();
    _scheduleMediaSession();
  }

  void _schedulePersist() {
    if (_persistTimer?.isActive ?? false) return;
    _persistTimer = Timer(const Duration(milliseconds: 700), () {
      _persistTimer = null;
      unawaited(persistNow());
    });
  }

  // Сохраняет всё, что нужно для продолжения после выгрузки процесса:
  // очередь (её порядок задаёт следующий трек), индекс, позицию и режимы.
  Future<void> persistNow() async {
    if (_disposed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyHasState, _hasPlaybackState);
      await prefs.setStringList(_keyQueue, [
        for (final track in _queue) track.id,
      ]);
      await prefs.setBool(_keyQueueIsLibrary, _queueIsLibrary);
      await prefs.setInt(_keyIndex, _index);
      await prefs.setInt(_keyPosition, _position.inMilliseconds);
      await prefs.setDouble(_keyVolume, _volume);
      await prefs.setBool(_keyShuffle, _shuffle);
      await prefs.setString(_keyRepeat, _repeat.name);
    } catch (_) {
      // Хранилище недоступно — продолжаем без сохранения.
    }
  }

  // Возвращает трек и позицию после полного закрытия приложения.
  // Вызывается один раз, когда библиотека уже прочитала файлы.
  // Намеренно не запускает звук: пользователь сам нажмёт play.
  Future<void> restore() async {
    if (_disposed || _loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(_keyHasState) ?? false)) return;
      final ids = prefs.getStringList(_keyQueue) ?? const <String>[];
      final byId = <String, Track>{};
      for (final track in _library?.tracks ?? const <Track>[]) {
        byId[track.id] = track;
      }
      for (final track in Track.builtIn) {
        byId.putIfAbsent(track.id, () => track);
      }
      final queue = <Track>[];
      for (final id in ids) {
        final track = byId[id];
        if (track != null) queue.add(track);
      }
      if (queue.isEmpty) return;
      _queue = queue;
      _queueIsLibrary = prefs.getBool(_keyQueueIsLibrary) ?? false;
      _index = (prefs.getInt(_keyIndex) ?? 0).clamp(0, queue.length - 1).toInt();
      _volume = (prefs.getDouble(_keyVolume) ?? 1).clamp(0.0, 1.0).toDouble();
      _shuffle = prefs.getBool(_keyShuffle) ?? false;
      final repeatName = prefs.getString(_keyRepeat) ?? PlaybackRepeat.off.name;
      _repeat = PlaybackRepeat.values.firstWhere(
        (mode) => mode.name == repeatName,
        orElse: () => PlaybackRepeat.off,
      );
      _hasPlaybackState = true;
      final saved = Duration(milliseconds: prefs.getInt(_keyPosition) ?? 0);
      final track = _queue[_index];
      _loadCoverArt();
      try {
        await _player.setSource(_sourceFor(track));
        await _player.setVolume(_volume);
        final known = track.duration;
        var position = saved;
        final max = known?.inMilliseconds ?? 0;
        if (max > 0) {
          // Не встаём ровно на конец: иначе плеер сразу перескочит трек.
          final limit = max > 1500 ? max - 1500 : max;
          if (position.inMilliseconds > limit) {
            position = Duration(milliseconds: limit);
          }
        }
        if (position > Duration.zero) await _player.seek(position);
        _duration = known ?? Duration.zero;
        _position = position;
        _loaded = true;
        _playing = false;
        _status = PlaybackStatus.paused;
        notifyListeners();
      } catch (_) {
        // Файл могли удалить с телефона — трек остаётся в очереди, но
        // загрузится только по нажатию play.
        _loaded = false;
        _duration = track.duration ?? Duration.zero;
        _position = Duration.zero;
        _status = PlaybackStatus.ready;
        notifyListeners();
      }
    } catch (_) {
      // Сохранения нет или хранилище недоступно — обычный запуск.
    }
  }

  void _scheduleMediaSession() {
    if (!isAndroidPlatform || _disposed) return;
    if (_mediaSyncTimer?.isActive ?? false) return;
    _mediaSyncTimer = Timer(const Duration(milliseconds: 300), () {
      _mediaSyncTimer = null;
      unawaited(_pushMediaSession());
    });
  }

  Future<void> _pushMediaSession() async {
    if (_disposed) return;
    if (!hasTrack) {
      await clearAndroidMediaSession();
      return;
    }
    await updateAndroidMediaSession(
      title: track.title,
      artist: track.artist,
      playing: _playing,
      positionMs: _position.inMilliseconds,
      durationMs: _duration.inMilliseconds,
      repeatMode: _repeat.name,
      shuffle: _shuffle,
      artwork: _mediaArtwork,
    );
  }

  // null выключает таймер; новая длительность перезапускает отсчёт.
  void setSleepTimer(Duration? duration) {
    _sleepTick?.cancel();
    _sleepTick = null;
    if (duration == null) {
      _sleepTimer = null;
      _sleepEndsAt = null;
      notifyListeners();
      return;
    }
    _sleepTimer = duration;
    _sleepEndsAt = DateTime.now().add(duration);
    _sleepTick = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _onSleepTick(),
    );
    notifyListeners();
  }

  void _onSleepTick() {
    final left = sleepRemaining;
    if (left == null) return;
    if (left <= Duration.zero) {
      _sleepTick?.cancel();
      _sleepTick = null;
      _sleepTimer = null;
      _sleepEndsAt = null;
      // Таймер сна — это «остановить», а не «закрыть»: только пауза.
      if (_playing) togglePlay();
      notifyListeners();
      return;
    }
    // Каждую секунду обновляем обратный отсчёт в настройках.
    notifyListeners();
  }

  // Все картинки полосы грузим одним пакетом: меньше уведомлений и повторов.
  // Источник — сначала папка скина, потом встроенный набор.
  Future<void> _loadImages() async {
    final files = ['thumb.png', 'empty_track.png', 'filled_track.png'];
    final bytes = await Future.wait([
      for (final file in files) SkinManager.instance.loadBytes(file),
    ]);
    if (_disposed) return;
    final images = <ui.Image?>[];
    for (final data in bytes) {
      if (data == null) {
        images.add(null);
        continue;
      }
      try {
        images.add(await decodeSprite(data));
      } catch (_) {
        images.add(null);
      }
    }
    if (_disposed) {
      for (final image in images) {
        image?.dispose();
      }
      return;
    }
    _retire(_thumbImage);
    _retire(_emptyTrackImage);
    _retire(_filledTrackImage);
    _thumbImage = images[0];
    _emptyTrackImage = images[1];
    _filledTrackImage = images[2];
    notifyListeners();
  }

  // Старые картинки не уничтожаем в тот же кадр: полоса может ещё
  // дорисовываться. Складываем до dispose — их всего несколько.
  void _retire(ui.Image? image) {
    if (image != null) _retiredImages.add(image);
  }

  void _onSkinChanged() {
    _loadImages();
    _loadCoverArt();
  }

  Future<void> _loadCoverArt() async {
    final request = ++_coverRequest;
    // Пока новая обложка не прочитана, уведомление не должно показывать
    // картинку предыдущего трека.
    _mediaArtwork = null;
    // Явно выбранная обложка важнее встроенной. Если её нет — берём
    // картинку из файла (ID3 APIC, FLAC PICTURE, MP4 covr), а затем уже
    // случайную встроенную.
    final current = _queue.isEmpty ? null : track;
    final embedded = current == null || current.customCover
        ? null
        : current.artwork;
    Uint8List? bytes;
    if (embedded != null && embedded.isNotEmpty) {
      bytes = embedded;
    } else {
      final key = current?.cover;
      bytes = key == null ? null : await coverStore.loadBytes(key);
    }
    final art = await loadCoverArt(data: bytes);
    if (_disposed || request != _coverRequest) {
      art?.dispose();
      return;
    }
    // Эти же байты уходят в уведомление: отдельный декод там не нужен.
    _mediaArtwork = bytes;
    final old = _coverArt;
    _coverArt = art;
    if (old != null) _retiredCovers.add(old);
    notifyListeners();
  }

  // Синхронизация UI с реальным состоянием аудиоэлемента.
  Future<void> _pollPlayer() async {
    if (_polling || !_loaded || _disposed) return;
    _polling = true;
    try {
      final position = await _player.getCurrentPosition();
      final duration = await _player.getDuration();
      if (_disposed) return;

      final last = _lastPolledPosition;
      _lastPolledPosition = position;

      final delta = (position != null && last != null) ? position - last : null;
      // Обычное воспроизведение сдвигает позицию на время тика.
      // Большой скачок — это перемотка, а не смена состояния.
      final advanced =
          delta != null &&
          delta > const Duration(milliseconds: 40) &&
          delta < const Duration(seconds: 2);
      final seeked =
          delta != null && delta.abs() > const Duration(milliseconds: 500);

      if (seeked) {
        _advanceTicks = 0;
        _stalledTicks = 0;
      } else if (advanced) {
        _advanceTicks++;
        _stalledTicks = 0;
      } else {
        _advanceTicks = 0;
        if (_playing) _stalledTicks++;
      }

      // После локального клика (пауза, смена трека) позиция ещё несколько
      // тиков «доезжает». В это окно состояние по позиции не выводим, иначе
      // кнопка play/pause успевает моргнуть дважды.
      final lastAction = _lastLocalAction;
      final inLocalGrace =
          lastAction != null &&
          DateTime.now().difference(lastAction) <
              const Duration(milliseconds: 900);
      // Перемотка: аудио применяет новую позицию не мгновенно (буферизация),
      // поэтому подпись времени держим на цели, а не на старом месте.
      final seekPending = _seekPendingFor(position);
      if (inLocalGrace) {
        _advanceTicks = 0;
        _stalledTicks = 0;
      }

      // Воспроизведение считаем внешним, если позиция растёт три тика подряд
      // (одиночный скачок — это перемотка). Пауза — если рост пропал на ~0,3 с.
      bool newIsPlaying = _playing;
      PlaybackStatus? newStatus;
      if (!inLocalGrace && !_playing && _advanceTicks >= 3) {
        newIsPlaying = true;
        newStatus = PlaybackStatus.playing;
      } else if (!inLocalGrace && _playing && _stalledTicks >= 3) {
        newIsPlaying = false;
        newStatus = PlaybackStatus.paused;
        _stalledTicks = 0;
      }

      final newPosition = seekPending ? _position : (position ?? _position);
      final newDuration =
          (duration != null &&
              duration > Duration.zero &&
              duration.inHours < 24)
          ? duration
          : _duration;

      final playingChanged = newIsPlaying != _playing;
      if (newPosition != _position ||
          newDuration != _duration ||
          playingChanged) {
        _position = newPosition;
        _duration = newDuration;
        _playing = newIsPlaying;
        if (newStatus != null) _status = newStatus;
        notifyListeners();
        // Держим системный попап в курсе: play или пауза.
        if (playingChanged) setMediaPlaybackState(newIsPlaying);
      }
    } catch (_) {
      // Позиция недоступна (ещё не загружено) — просто ждём следующий тик.
    } finally {
      _polling = false;
    }
  }

  // Запуск ТРЕКА С НУЛЯ (при переключении треков).
  Future<void> _playCurrentTrack() async {
    if (_queue.isEmpty) return;
    _lastLocalAction = DateTime.now();
    _hasPlaybackState = true;
    // Фон и обложка меняются вместе с треком.
    _loadCoverArt();
    try {
      await _player.stop(); // Сбрасываем старый трек полностью
      final track = _queue[_index.clamp(0, _queue.length - 1)];
      await _player.play(_sourceFor(track));
      // Громкость приложения живёт в GainNode веба; после stop() ставим её
      // ещё раз, чтобы новый трек не начал играть на полной.
      await _player.setVolume(_volume);
      setMediaMetadata(
        title: track.title,
        artist: track.artist,
        // Плоская квадратная обложка: системный попап не умеет GIF.
        artwork: Uri.base.resolve('assets/assets/cover.png').toString(),
      );
      if (_disposed) return;
      _loaded = true;
      _position = Duration.zero;
      _playing = true;
      _status = PlaybackStatus.playing;
      notifyListeners();
      setMediaPlaybackState(true);
    } catch (_) {
      if (_disposed) return;
      _status = PlaybackStatus.error;
      _playing = false;
      notifyListeners();
      setMediaPlaybackState(false);
    }
  }

  // Источник звука зависит от того, откуда пришёл трек.
  Source _sourceFor(Track track) {
    switch (track.origin) {
      case TrackOrigin.asset:
        return AssetSource(track.location);
      case TrackOrigin.file:
        return DeviceFileSource(track.location);
      case TrackOrigin.blob:
        return UrlSource(track.location);
    }
  }

  Future<void> togglePlay() async {
    _lastLocalAction = DateTime.now();
    if (_playing) {
      await _player.pause();
      if (_disposed) return;
      _playing = false;
      _status = PlaybackStatus.paused;
      notifyListeners();
      setMediaPlaybackState(false);
      return;
    }
    if (!_loaded) {
      if (_queue.isEmpty) return;
      _playCurrentTrack();
      return;
    }
    // Пауза фиксирует текущую позицию аудиоэлемента. Это важно, если его
    // поставили на паузу извне (AirPods): иначе resume() начнёт с нуля.
    await _player.pause();
    await _player.resume();
    if (_disposed) return;
    _playing = true;
    _status = PlaybackStatus.playing;
    notifyListeners();
    setMediaPlaybackState(true);
  }

  void setVolume(double value) {
    _volume = value.clamp(0.0, 1.0);
    _player.setVolume(_volume);
    notifyListeners();
  }

  // Перемотка по полосе: доля 0..1 от длительности.
  // Подпись времени обновляем сразу, аудио — не чаще раза в 120 мс.
  void seekTo(double fraction) {
    if (_duration.inMilliseconds <= 0) return;
    final target = _seekTarget(fraction);
    // Перемотка тоже локальное действие: иначе медленное движение бегунка
    // на паузе выглядит для опроса как «воспроизведение пошло».
    _lastLocalAction = DateTime.now();
    _lastSeekAction = _lastLocalAction;
    _scrubbing = true;
    _position = target;
    notifyListeners();
    final now = DateTime.now();
    if (now.difference(_lastSeekSent) > const Duration(milliseconds: 120)) {
      _lastSeekSent = now;
      _player.seek(target);
    }
  }

  // Отпустили бегунок — перематываем точно в конечную точку.
  void finishSeek(double fraction) {
    if (_duration.inMilliseconds <= 0) return;
    _scrubbing = false;
    _lastSeekSent = DateTime.fromMillisecondsSinceEpoch(0);
    _lastSeekAction = DateTime.now();
    // Дотянули до самого конца — это «трек закончился», берём следующий.
    if (fraction >= 0.999) {
      playNext(automatic: true);
      return;
    }
    final target = _seekTarget(fraction);
    _position = target;
    notifyListeners();
    _player.seek(target);
  }

  // Перемотка не должна попадать ровно в конец: иначе плеер считает трек
  // завершённым и переключает его, пока бегунок ещё под пальцем.
  Duration _seekTarget(double fraction) {
    final total = _duration.inMilliseconds;
    final maxMs = total > 500 ? total - 500 : total;
    final ms = (total * fraction).round();
    return Duration(milliseconds: ms > maxMs ? maxMs : ms);
  }

  // Перемотка на шаг (стрелки ← → в полном плеере).
  void seekBy(Duration delta) {
    final total = _duration.inMilliseconds;
    if (total <= 0) return;
    final ms = (_position + delta).inMilliseconds.clamp(0, total);
    finishSeek(ms / total);
  }

  // Перемотка из уведомления и с экрана блокировки: там позиция в мс.
  void seekToMilliseconds(int milliseconds) {
    final total = _duration.inMilliseconds;
    if (total <= 0) return;
    finishSeek((milliseconds / total).clamp(0.0, 1.0).toDouble());
  }

  // Аудио ещё не встало на новую позицию после перемотки.
  // Как только плеер догнал цель — снова верим его позиции.
  bool _seekPendingFor(Duration? position) {
    final lastSeek = _lastSeekAction;
    if (lastSeek == null) return false;
    if (DateTime.now().difference(lastSeek) >=
        const Duration(milliseconds: 900)) {
      return false;
    }
    if (position != null &&
        (position - _position).abs() <= const Duration(seconds: 1)) {
      return false;
    }
    return true;
  }

  // Играть список с выбранного места: так запускаются библиотека,
  // избранное, плейлист и результаты поиска. Дальше стрелки листают
  // именно этот список.
  void playFrom(List<Track> tracks, int index, {bool autoplay = true}) {
    if (tracks.isEmpty) return;
    _queueIsLibrary = false;
    _queue = List<Track>.of(tracks);
    _index = index.clamp(0, _queue.length - 1);
    _hasPlaybackState = true;
    notifyListeners();
    if (autoplay) _playCurrentTrack();
  }

  // Вернуть очередь ко всей библиотеке (например, после поиска).
  void playLibrary({Track? start}) {
    final tracks = _library?.tracks ?? Track.builtIn;
    if (tracks.isEmpty) return;
    _queueIsLibrary = true;
    _queue = List<Track>.of(tracks);
    final index = start == null
        ? 0
        : _queue.indexWhere((t) => t.id == start.id);
    _index = index < 0 ? 0 : index;
    _hasPlaybackState = true;
    notifyListeners();
    _playCurrentTrack();
  }

  // Библиотека поменялась: очередь библиотеки обновляем целиком, а
  // плейлист/поиск только чистим от удалённых треков.
  void _onLibraryChanged() {
    if (_disposed) return;
    final tracks = _library?.tracks ?? const <Track>[];
    final previousCover = _queue.isEmpty ? null : track.cover;
    final previousArtwork = _queue.isEmpty ? null : track.artwork;
    final previousCustom = _queue.isEmpty ? false : track.customCover;
    if (_queueIsLibrary) {
      final currentId = _queue.isEmpty ? null : track.id;
      _queue = List<Track>.of(tracks);
      final index = currentId == null
          ? 0
          : _queue.indexWhere((t) => t.id == currentId);
      _index = index < 0 ? 0 : index;
      // Обложку могли поменять в контекстном меню — перечитываем фон.
      final currentArtwork = _queue.isEmpty ? null : track.artwork;
      if ((_queue.isEmpty ? null : track.cover) != previousCover ||
          currentArtwork != previousArtwork ||
          (_queue.isEmpty ? false : track.customCover) != previousCustom) {
        _loadCoverArt();
      }
      notifyListeners();
      return;
    }
    final ids = tracks.map((t) => t.id).toSet();
    final byId = {for (final track in tracks) track.id: track};
    final before = _queue.length;
    final currentId = _queue.isEmpty ? null : track.id;
    _queue.removeWhere((t) => !ids.contains(t.id));
    // Название, автор и обложка могли поменяться вручную — обновляем очередь.
    var changed = _queue.length != before;
    var coverChanged = false;
    for (var i = 0; i < _queue.length; i++) {
      final fresh = byId[_queue[i].id];
      if (fresh == null) continue;
      if (fresh.title != _queue[i].title ||
          fresh.artist != _queue[i].artist ||
          fresh.duration != _queue[i].duration ||
          fresh.cover != _queue[i].cover ||
          fresh.artwork != _queue[i].artwork ||
          fresh.customCover != _queue[i].customCover) {
        if (fresh.cover != _queue[i].cover ||
            fresh.artwork != _queue[i].artwork ||
            fresh.customCover != _queue[i].customCover) {
          coverChanged = true;
        }
        _queue[i] = fresh;
        changed = true;
      }
    }
    if (!changed) return;
    final index = currentId == null
        ? 0
        : _queue.indexWhere((t) => t.id == currentId);
    _index = index < 0 ? 0 : index;
    if (coverChanged) _loadCoverArt();
    notifyListeners();
  }

  // Случайный порядок и повтор: состояние живёт здесь, поэтому обе кнопки
  // (полный и мини-плеер) и горячие клавиши всегда показывают одно и то же.
  void toggleShuffle() {
    _shuffle = !_shuffle;
    notifyListeners();
  }

  void setShuffle(bool value) {
    if (_shuffle == value) return;
    _shuffle = value;
    notifyListeners();
  }

  // Выкл. → весь список → один трек → выкл.
  void cycleRepeat() {
    _repeat = switch (_repeat) {
      PlaybackRepeat.off => PlaybackRepeat.all,
      PlaybackRepeat.all => PlaybackRepeat.one,
      PlaybackRepeat.one => PlaybackRepeat.off,
    };
    notifyListeners();
  }

  void setRepeatMode(PlaybackRepeat mode) {
    if (_repeat == mode) return;
    _repeat = mode;
    notifyListeners();
  }

  // automatic == true — трек закончился сам. Ручное нажатие «следующий»
  // на последнем треке возвращается к началу, даже если повтор выключен.
  void playNext({bool automatic = false}) {
    if (_queue.isEmpty) return;
    final next = nextTrackIndex(
      current: _index,
      length: _queue.length,
      shuffle: _shuffle,
      repeat: _repeat,
      automatic: automatic,
    );
    if (next == null) {
      // Список закончился, повтор выключен: остаёмся на последнем треке.
      _playing = false;
      _status = PlaybackStatus.paused;
      _position = _duration;
      notifyListeners();
      setMediaPlaybackState(false);
      return;
    }
    // «Повтор одного» при автопереходе — тот же трек с начала.
    _index = next;
    notifyListeners();
    _playCurrentTrack();
  }

  void playPrevious() {
    if (_queue.isEmpty) return;
    _index = previousTrackIndex(
      current: _index,
      length: _queue.length,
      shuffle: _shuffle,
    );
    notifyListeners();
    _playCurrentTrack();
  }

  @override
  void dispose() {
    _disposed = true;
    _persistTimer?.cancel();
    _mediaSyncTimer?.cancel();
    SkinManager.instance.removeListener(_onSkinChanged);
    _library?.removeListener(_onLibraryChanged);
    _syncTimer?.cancel();
    _sleepTick?.cancel();
    _durationSub.cancel();
    _positionSub.cancel();
    _completeSub.cancel();
    _player.dispose();
    _thumbImage?.dispose();
    _emptyTrackImage?.dispose();
    _filledTrackImage?.dispose();
    _coverArt?.dispose();
    for (final image in _retiredImages) {
      image.dispose();
    }
    for (final cover in _retiredCovers) {
      cover.dispose();
    }
    super.dispose();
  }
}
