import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_bridge.dart';
import 'app_theme.dart';
import 'audio_engine.dart';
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
  PlaybackController({MusicLibrary? library, int Function()? crossfadeSeconds})
    : _library = library,
      _crossfadeSeconds = crossfadeSeconds ?? (() => 0),
      _queue = List<Track>.of(library?.tracks ?? const <Track>[]) {
    _library?.addListener(_onLibraryChanged);
    // Два плеера: активный играет текущий трек, второй ждёт для кроссфейда.
    // Подписки одинаковые, но события второго игнорируются, пока он не
    // станет активным.
    for (final player in _players) {
      _durationSubs.add(
        player.onDurationChanged.listen((duration) {
          if (_disposed || player != _player) return;
          _duration = duration;
          notifyListeners();
        }),
      );
      _positionSubs.add(
        player.onPositionChanged.listen((position) {
          // Пока бегунок под пальцем (или аудио догоняет перемотку), позицию
          // ведём по цели, иначе подпись времени дёргается назад.
          if (_disposed || player != _player) return;
          if (_scrubbing || _seekPendingFor(position)) return;
          _position = position;
          notifyListeners();
        }),
      );
      _completeSubs.add(
        player.onPlayerComplete.listen((_) {
          if (_disposed || player != _player) return;
          // Бегунок под пальцем или идёт кроссфейд: переход сделает он.
          if (_scrubbing || _crossfading) return;
          playNext(automatic: true);
        }),
      );
    }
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

  final List<AudioEngine> _players = [createAudioEngine(), createAudioEngine()];

  AudioEngine get _player => _players[_active];
  AudioEngine get _idle => _players[1 - _active];

  int _active = 0;

  // Откуда брать длительность кроссфейда (настройка пользователя).
  final int Function() _crossfadeSeconds;

  Timer? _crossfadeTimer;
  bool _crossfading = false;
  int? _crossfadeTarget;

  // Библиотека, за которой следит плеер: если трек удалили или добавили,
  // очередь обновляется сама.
  final MusicLibrary? _library;
  List<Track> _queue;
  // Очередь совпадает с библиотекой (а не с плейлистом или поиском).
  bool _queueIsLibrary = true;

  // ИСТОРИЯ ПРОСЛУШИВАНИЯ
  // Треки, которые уже играли до текущего. Нужна окну очереди: показать
  // «Ранее», а не только текущий трек и то, что будет дальше. Живёт в
  // пределах сеанса; на диск не пишется, чтобы после запуска не выдавать
  // старые треки за только что прослушанные.
  static const int _historyLimit = 30;
  final List<Track> _history = [];
  // Последний трек, который реально запускался: по нему понимаем, что
  // пора записать предыдущий в историю.
  Track? _startedTrack;

  int _index = 0;
  bool _playing = false;
  bool _loaded = false;
  bool _disposed = false;
  PlaybackStatus _status = PlaybackStatus.ready;
  double _volume = 1.0;
  // Случайный порядок и повтор по умолчанию выключены, как и просили.
  bool _shuffle = false;
  // Мешок и история для случайного порядка: «назад» идёт по реально
  // сыгранным трекам, новый круг начинается только после полного.
  final ShuffleHistory _shuffleHistory = ShuffleHistory();
  PlaybackRepeat _repeat = PlaybackRepeat.off;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;

  final List<StreamSubscription<Duration>> _durationSubs = [];
  final List<StreamSubscription<Duration>> _positionSubs = [];
  final List<StreamSubscription<void>> _completeSubs = [];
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
  static const String _keyQueueJson = 'playback.queueJson';
  static const String _keyQueueIsLibrary = 'playback.queueIsLibrary';
  static const String _keyIndex = 'playback.index';
  static const String _keyPosition = 'playback.positionMs';
  static const String _keyVolume = 'playback.volume';
  static const String _keyShuffle = 'playback.shuffle';
  static const String _keyRepeat = 'playback.repeat';

  bool _hasPlaybackState = false;
  // Пока восстановление не закончилось, сохранять нельзя: первое чтение
  // библиотеки и загрузка картинок шлют notifyListeners раньше restore(),
  // и таймер успевал записать пустую очередь поверх последнего трека.
  bool _canPersist = false;
  bool _restoring = false;
  // Позиция, которую нужно применить после неудачной загрузки источника
  // (например, разрешение на музыку ещё не выдано). Так пользователь не
  // теряет место, даже если нажал play до повторного restore().
  Duration _pendingResume = Duration.zero;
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

  // Порядок, в котором пойдут треки после текущего. Учитывает повтор и
  // случайный режим, поэтому очередь совпадает с реальным переходом.
  List<int> get _upcomingIndices {
    if (_queue.isEmpty) return const [];
    final indices = <int>[];
    if (_repeat == PlaybackRepeat.one) {
      indices.add(_index);
    } else if (_shuffle) {
      indices.addAll(
        _shuffleHistory.upcoming(_index, _queue.length, limit: _queue.length),
      );
    } else {
      for (var i = _index + 1; i < _queue.length; i++) {
        indices.add(i);
      }
      if (_repeat == PlaybackRepeat.all) {
        // Текущий трек уже показан отдельной строкой «Сейчас». Второй раз
        // в конце списка он не нужен — иначе его можно было бы «удалить»
        // из очереди, хотя он играет прямо сейчас.
        for (var i = 0; i < _index; i++) {
          indices.add(i);
        }
      }
    }
    return indices;
  }

  List<Track> get upcomingTracks => [
    for (final index in _upcomingIndices)
      _queue[index.clamp(0, _queue.length - 1)],
  ];

  // То, что уже отыграло до текущего трека. Старые записи сверху, самая
  // свежая — прямо над «Сейчас».
  List<Track> get historyTracks => List.unmodifiable(_history);

  // В случайном порядке список — это история и мешок, а не порядок самой
  // очереди; переставлять такие строки бессмысленно. При повторе одного
  // трека следующий всегда тот же, поэтому редактирование тоже выключено.
  bool get canEditQueue =>
      _queue.length > 1 && !_shuffle && _repeat != PlaybackRepeat.one;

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
    if (_disposed || !_canPersist || _restoring) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyHasState, _hasPlaybackState);
      await prefs.setStringList(_keyQueue, [
        for (final track in _queue) track.id,
      ]);
      // Полные данные очереди: после перезапуска трек можно вернуть даже
      // раньше, чем библиотека успела прочитать папки и разрешения.
      await prefs.setString(
        _keyQueueJson,
        jsonEncode([for (final track in _queue) _trackToJson(track)]),
      );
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

  // Компактная запись трека для восстановления очереди. Обложка хранится
  // ключом: сами байты лежат в CoverStore и не раздувают настройки.
  Map<String, Object?> _trackToJson(Track track) => {
    'id': track.id,
    'title': track.title,
    'artist': track.artist,
    'origin': track.origin.name,
    'location': track.location,
    if (track.fileName != null) 'fileName': track.fileName,
    if (track.duration != null) 'durationMs': track.duration!.inMilliseconds,
    if (track.cover != null) 'cover': track.cover,
    'customCover': track.customCover,
  };

  Track? _trackFromJson(Object? data) {
    if (data is! Map) return null;
    final id = data['id'];
    final title = data['title'];
    final artist = data['artist'];
    final location = data['location'];
    final originName = data['origin'];
    if (id is! String || title is! String || artist is! String) return null;
    if (location is! String || originName is! String) return null;
    final origin = TrackOrigin.values.firstWhere(
      (value) => value.name == originName,
      orElse: () => TrackOrigin.file,
    );
    final durationMs = data['durationMs'];
    final fileName = data['fileName'];
    final cover = data['cover'];
    return Track(
      id: id,
      title: title,
      artist: artist,
      origin: origin,
      location: location,
      fileName: fileName is String ? fileName : null,
      duration: durationMs is num
          ? Duration(milliseconds: durationMs.toInt())
          : null,
      cover: cover is String ? cover : null,
      customCover: data['customCover'] == true,
    );
  }

  // Возвращает трек и позицию после полного закрытия приложения.
  // Вызывается один раз, когда библиотека уже прочитала файлы.
  // Намеренно не запускает звук: пользователь сам нажмёт play.
  //
  // Если источник не открылся (на телефоне разрешение на музыку спрашивают
  // после первого кадра), сохранение на диске остаётся нетронутым. Повторный
  // вызов restore() после выдачи доступа попробует загрузить трек снова —
  // так последняя позиция не превращается в 00:00.
  Future<void> restore() async {
    if (_disposed || _loaded || _restoring) return;
    _restoring = true;
    try {
      final prefs = await SharedPreferences.getInstance();

      // Громкость и режимы возвращаем всегда, даже если очередь ещё не
      // готова: на телефоне доступ к папкам спрашивается после первого кадра.
      _volume = (prefs.getDouble(_keyVolume) ?? _volume)
          .clamp(0.0, 1.0)
          .toDouble();
      _shuffle = prefs.getBool(_keyShuffle) ?? _shuffle;
      final repeatName = prefs.getString(_keyRepeat) ?? _repeat.name;
      _repeat = PlaybackRepeat.values.firstWhere(
        (mode) => mode.name == repeatName,
        orElse: () => PlaybackRepeat.off,
      );
      await _player.setVolume(_volume);

      if (!(prefs.getBool(_keyHasState) ?? false)) {
        // Сохранения нет — можно писать новое состояние с чистого листа.
        _canPersist = true;
        notifyListeners();
        return;
      }

      // Сначала пробуем полную очередь: она не зависит от того, успела ли
      // библиотека прочитать папки и получить разрешение на музыку.
      final queue = <Track>[];
      final rawQueue = prefs.getString(_keyQueueJson);
      if (rawQueue != null && rawQueue.isNotEmpty) {
        try {
          final data = jsonDecode(rawQueue);
          if (data is List) {
            for (final item in data) {
              final track = _trackFromJson(item);
              if (track != null) queue.add(track);
            }
          }
        } catch (_) {
          // Повреждённая запись — ниже попробуем старый формат по id.
        }
      }
      // Старый формат: только id, трек ищем в уже прочитанной библиотеке.
      if (queue.isEmpty) {
        final ids = prefs.getStringList(_keyQueue) ?? const <String>[];
        final byId = <String, Track>{};
        for (final track in _library?.tracks ?? const <Track>[]) {
          byId[track.id] = track;
        }
        for (final id in ids) {
          final track = byId[id];
          if (track != null) queue.add(track);
        }
      }
      if (queue.isEmpty) {
        _canPersist = true;
        notifyListeners();
        return;
      }

      _queue = queue;
      _queueIsLibrary = prefs.getBool(_keyQueueIsLibrary) ?? false;
      _index = (prefs.getInt(_keyIndex) ?? 0)
          .clamp(0, queue.length - 1)
          .toInt();
      // Сохранённая очередь библиотеки могла ссылаться на трек, которого
      // больше нет: например, встроенные демо-треки убрали в новой версии.
      // Библиотека уже прочитана — берём её состав, а не устаревшую копию.
      if (_queueIsLibrary && (_library?.isReady ?? false)) {
        final libraryTracks = _library!.tracks;
        final currentId = _queue[_index].id;
        final found = libraryTracks.indexWhere((item) => item.id == currentId);
        if (found < 0) {
          // Текущего трека нет — начинаем с начала библиотеки, без призрака.
          _queue = List<Track>.of(libraryTracks);
          _index = 0;
          _hasPlaybackState = libraryTracks.isNotEmpty;
          _loaded = false;
          _status = PlaybackStatus.ready;
          _duration = libraryTracks.isEmpty
              ? Duration.zero
              : (libraryTracks.first.duration ?? Duration.zero);
          _position = Duration.zero;
          _pendingResume = Duration.zero;
          _canPersist = true;
          notifyListeners();
          unawaited(persistNow());
          return;
        }
        _queue = List<Track>.of(libraryTracks);
        _index = found;
      }
      if (_shuffle) _shuffleHistory.reset(_index, _queue.length);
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
        _duration = known ?? Duration.zero;
        _position = position;
        _pendingResume = Duration.zero;
        // Пока аудио догоняет восстановленную позицию, первый нулевой тик
        // плеера не должен сбросить подпись времени в начало.
        _lastPolledPosition = position;
        _lastLocalAction = DateTime.now();
        _lastSeekAction = position > Duration.zero ? DateTime.now() : null;
        if (position > Duration.zero) {
          await _player.seek(position);
          // Часть платформ применяет seek только после полной подготовки
          // источника. Если позиция всё ещё ноль — повторяем один раз.
          final applied = await _player.getCurrentPosition();
          if (applied == null || applied.inMilliseconds < 100) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
            await _player.seek(position);
          }
          _lastSeekAction = DateTime.now();
        }
        _loaded = true;
        _playing = false;
        _status = PlaybackStatus.paused;
        // Только теперь можно писать: до этого момента на диске лежит
        // последняя позиция, и запись нуля её бы уничтожила.
        _canPersist = true;
        notifyListeners();
      } catch (_) {
        // Файл могли удалить с телефона или доступ ещё не выдан. Очередь и
        // сохранённое время показываем как есть, но на диск ничего не пишем:
        // следующий restore() (после разрешения) попробует снова.
        _loaded = false;
        _duration = track.duration ?? Duration.zero;
        _position = saved;
        _pendingResume = saved;
        _status = PlaybackStatus.ready;
        notifyListeners();
      }
    } catch (_) {
      // Хранилище недоступно — обычный запуск, без ложной записи.
      _canPersist = true;
    } finally {
      _restoring = false;
    }
  }

  // Повторная попытка после выдачи доступа к музыке или возвращения из
  // другого приложения. Если плеер уже загружен, вызов ничего не делает.
  Future<void> retryRestore() async {
    if (_disposed || _loaded) return;
    if (_restoring) {
      // Первая попытка ещё идёт: даём ей закончиться, затем пробуем снова.
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    if (_disposed || _loaded) return;
    await restore();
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
      repeatLabel: switch (_repeat) {
        PlaybackRepeat.off => L10n.t("Повтор выключен", "Repeat off"),
        PlaybackRepeat.all => L10n.t("Повтор всего списка", "Repeat all"),
        PlaybackRepeat.one => L10n.t("Повтор одного трека", "Repeat one"),
      },
      shuffleLabel: _shuffle
          ? L10n.t("Перемешивание включено", "Shuffle on")
          : L10n.t("Перемешивание выключено", "Shuffle off"),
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
    refreshThemeArt();
  }

  // Пересобрать фон и картинки под текущую палитру. Вызывается при смене
  // скина или своих цветов: размытая обложка окрашивается в цвета темы,
  // поэтому без пересборки на экране остаётся старый оттенок.
  void refreshThemeArt() {
    _loadImages();
    _loadCoverArt();
  }

  // Запоминаем трек, который играл до текущего. Вызывается в момент
  // запуска нового трека (обычный переход, кроссфейд, выбор в очереди).
  void _markStarted() {
    final current = _queue.isEmpty ? null : track;
    final previous = _startedTrack;
    if (previous != null && (current == null || previous.id != current.id)) {
      _history.add(previous);
      if (_history.length > _historyLimit) {
        _history.removeRange(0, _history.length - _historyLimit);
      }
    }
    // Текущий трек не должен одновременно висеть в «Ранее»: если его
    // вернули из истории, старая запись больше не актуальна.
    if (current != null) {
      _history.removeWhere((item) => item.id == current.id);
    }
    _startedTrack = current;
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
    final art = await loadCoverArt(
      data: bytes,
      fallback: AppColors.accentCoverPalette,
    );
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

      // Во время кроссфейда уходящий трек может дойти до конца и замереть,
      // хотя музыка продолжается: это не пауза, переходом управляет fade.
      if (_crossfading) {
        _advanceTicks = 0;
        _stalledTicks = 0;
      }

      // Воспроизведение считаем внешним, если позиция растёт три тика подряд
      // (одиночный скачок — это перемотка). Пауза — если рост пропал на ~0,3 с.
      bool newIsPlaying = _playing;
      PlaybackStatus? newStatus;
      if (!inLocalGrace && !_crossfading && !_playing && _advanceTicks >= 3) {
        newIsPlaying = true;
        newStatus = PlaybackStatus.playing;
      } else if (!inLocalGrace &&
          !_crossfading &&
          _playing &&
          _stalledTicks >= 3) {
        newIsPlaying = false;
        newStatus = PlaybackStatus.paused;
        _stalledTicks = 0;
      }

      final newPosition = seekPending
          ? _position
          : _keepPausedPosition(position ?? _position);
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
      // Кроссфейд запускаем только при естественном ходе трека, а не после
      // перемотки или локального клика. Проверка секунд внутри метода.
      if (advanced && !inLocalGrace && !seekPending && _playing) {
        unawaited(_maybeStartCrossfade(newPosition));
      }
    } catch (_) {
      // Позиция недоступна (ещё не загружено) — просто ждём следующий тик.
    } finally {
      _polling = false;
    }
  }

  // КРОССФЕЙД
  // Следующий трек известен заранее: в обычном режиме это сосед по списку,
  // в случайном — первый из мешка. До конца текущего трека остаётся N секунд,
  // поэтому оба плеера плавно меняют громкость.

  int? _peekNextIndex({required bool automatic}) {
    if (_queue.isEmpty) return null;
    if (automatic && _repeat == PlaybackRepeat.one) return _index;
    if (_shuffle) return _shuffleHistory.peekNext(_index, _queue.length);
    return nextTrackIndex(
      current: _index,
      length: _queue.length,
      shuffle: false,
      repeat: _repeat,
      automatic: automatic,
    );
  }

  int? _commitNextIndex({required bool automatic}) {
    if (_queue.isEmpty) return null;
    if (automatic && _repeat == PlaybackRepeat.one) return _index;
    if (_shuffle) return _shuffleHistory.next(_index, _queue.length);
    return nextTrackIndex(
      current: _index,
      length: _queue.length,
      shuffle: false,
      repeat: _repeat,
      automatic: automatic,
    );
  }

  Future<void> _maybeStartCrossfade(Duration position) async {
    final seconds = _crossfadeSeconds();
    if (seconds <= 0 || _crossfading || _disposed) return;
    if (!_playing || _scrubbing || _repeat == PlaybackRepeat.one) return;
    if (_queue.length < 2 || _duration <= Duration.zero) return;
    final remaining = _duration - position;
    final fade = Duration(seconds: seconds);
    if (remaining <= Duration.zero || remaining > fade) return;
    final target = _peekNextIndex(automatic: true);
    if (target == null || target == _index) return;

    _crossfading = true;
    _crossfadeTarget = target;
    _lastLocalAction = DateTime.now();
    final idle = _idle;
    try {
      await idle.stop();
      // Тот же «смешивающий» контекст: входящий трек не должен забирать
      // фокус у уходящего и ставить его на паузу.
      await idle.setVolume(0);
      await idle.play(_sourceFor(_queue[target]));
      // play() мог выставить громкость по умолчанию — глушим ещё раз.
      await idle.setVolume(0);
    } catch (_) {
      _crossfading = false;
      _crossfadeTarget = null;
      try {
        await idle.stop();
      } catch (_) {
        // Второй плеер не запустился — обычная смена трека сработает сама.
      }
      return;
    }
    // Пока готовили источник, кроссфейд могли отменить (пауза, перемотка).
    if (_disposed || !_crossfading || _crossfadeTarget != target) {
      _crossfading = false;
      _crossfadeTarget = null;
      unawaited(idle.stop());
      unawaited(idle.setVolume(0));
      return;
    }

    final started = DateTime.now();
    final fadeMs = fade.inMilliseconds;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (_disposed || !_crossfading) return;
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      final t = (elapsed / fadeMs).clamp(0.0, 1.0);
      _player.setVolume(_volume * (1 - t));
      idle.setVolume(_volume * t);
      if (t >= 1) unawaited(_finishCrossfade(target));
    });
  }

  Future<void> _finishCrossfade(int target) async {
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    if (_disposed || !_crossfading || _crossfadeTarget != target) return;
    _crossfading = false;
    _crossfadeTarget = null;

    final old = _player;
    _active = 1 - _active;
    final fresh = _player;
    _index = _shuffle
        ? _shuffleHistory.adopt(_index, _queue.length, target)
        : target.clamp(0, _queue.length - 1);
    _markStarted();
    final track = _queue[_index];
    _lastLocalAction = DateTime.now();
    _lastSeekAction = null;
    _lastPolledPosition = null;
    _advanceTicks = 0;
    _stalledTicks = 0;
    _loaded = true;
    _playing = true;
    _status = PlaybackStatus.playing;
    try {
      await old.pause();
      await old.stop();
    } catch (_) {
      // Старый трек уже закончился — остановка не обязательна.
    }
    Duration? liveDuration;
    try {
      await fresh.setVolume(_volume);
      liveDuration = await fresh.getDuration();
      _position = await fresh.getCurrentPosition() ?? Duration.zero;
    } catch (_) {
      _position = Duration.zero;
    }
    _duration = liveDuration != null && liveDuration > Duration.zero
        ? liveDuration
        : track.duration ?? Duration.zero;
    _loadCoverArt();
    setMediaMetadata(
      title: track.title,
      artist: track.artist,
      artwork: Uri.base.resolve('assets/assets/cover.png').toString(),
    );
    if (_disposed) return;
    notifyListeners();
    setMediaPlaybackState(true);
  }

  // Отменяет кроссфейд: второй плеер замолкает, текущий возвращает громкость.
  void _cancelCrossfade() {
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    if (!_crossfading) return;
    _crossfading = false;
    _crossfadeTarget = null;
    final idle = _idle;
    unawaited(idle.stop());
    unawaited(idle.setVolume(0));
    unawaited(_player.setVolume(_volume));
  }

  // Запуск ТРЕКА С НУЛЯ (при переключении треков).
  Future<void> _playCurrentTrack() async {
    if (_queue.isEmpty) return;
    _cancelCrossfade();
    _markStarted();
    _lastLocalAction = DateTime.now();
    _hasPlaybackState = true;
    _canPersist = true;
    // Фон и обложка меняются вместе с треком.
    _loadCoverArt();
    try {
      await _player.stop(); // Сбрасываем старый трек полностью
      final track = _queue[_index.clamp(0, _queue.length - 1)];
      await _player.play(_sourceFor(track));
      // Громкость приложения живёт в GainNode веба; после stop() ставим её
      // ещё раз, чтобы новый трек не начал играть на полной.
      await _player.setVolume(_volume);
      // Если восстановить источник сразу не удалось (не выдан доступ), но
      // пользователь уже нажал play, возвращаем его сохранённое место.
      final resume = _pendingResume;
      _pendingResume = Duration.zero;
      if (resume > Duration.zero) {
        await _player.seek(resume);
        _position = resume;
        _lastPolledPosition = resume;
        _lastSeekAction = DateTime.now();
      } else {
        _position = Duration.zero;
      }
      setMediaMetadata(
        title: track.title,
        artist: track.artist,
        // Плоская квадратная обложка: системный попап не умеет GIF.
        artwork: Uri.base.resolve('assets/assets/cover.png').toString(),
      );
      if (_disposed) return;
      _loaded = true;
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
  AudioSourceRef _sourceFor(Track track) {
    switch (track.origin) {
      case TrackOrigin.asset:
        return AudioSourceRef(AudioSourceKind.asset, track.location);
      case TrackOrigin.file:
        return AudioSourceRef(AudioSourceKind.file, track.location);
      case TrackOrigin.blob:
        return AudioSourceRef(AudioSourceKind.url, track.location);
    }
  }

  Future<void> togglePlay() async {
    _lastLocalAction = DateTime.now();
    if (_playing) {
      // Пауза во время кроссфейда: второй трек замолкает, остаёмся на текущем.
      _cancelCrossfade();
      await _player.pause();
      if (_disposed) return;
      _playing = false;
      _status = PlaybackStatus.paused;
      notifyListeners();
      setMediaPlaybackState(false);
      // Пауза — самый вероятный момент, когда пользователь сворачивает
      // приложение. Пишем сразу, не ждём 700 мс: процесс могут выгрузить.
      unawaited(persistNow());
      return;
    }
    if (!_loaded) {
      if (_queue.isEmpty) return;
      _playCurrentTrack();
      return;
    }
    // Продолжаем восстановленный трек: с этого момента он считается
    // текущим, и при следующем переходе попадёт в «Ранее».
    if (_queue.isNotEmpty) _startedTrack ??= track;
    // Пауза фиксирует текущую позицию аудиоэлемента. Это важно, если его
    // поставили на паузу извне (AirPods): иначе resume() начнёт с нуля.
    // Заодно догоняем сохранённую позицию, если после запуска приложения
    // аудиоэлемент не применил seek и стоит на нуле.
    if (_position > Duration.zero) {
      final current = await _player.getCurrentPosition();
      if (current == null || current.inMilliseconds < 100) {
        await _player.seek(_position);
        _lastSeekAction = DateTime.now();
      }
    }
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

  // Эквалайзер применяется к обоим движкам: во время кроссфейда входящий
  // трек должен звучать с теми же полосами, что и уходящий. На Windows это
  // реальный фильтр libmpv, на телефоне — пустая операция (там работает
  // системный эквалайзер через мост Android).
  Future<void> setEqualizer(List<double> bands) async {
    for (final engine in _players) {
      await engine.setEqualizer(bands);
    }
  }

  // Перемотка по полосе: доля 0..1 от длительности.
  // Подпись времени обновляем сразу, аудио — не чаще раза в 120 мс.
  void seekTo(double fraction) {
    if (_duration.inMilliseconds <= 0) return;
    _cancelCrossfade();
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
    _cancelCrossfade();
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
    unawaited(persistNow());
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

  // Восстановленная позиция не должна обнуляться, если аудиоэлемент ещё
  // не применил seek после запуска (на медленных телефонах это бывает).
  // Ноль на паузе при уже известной ненулевой позиции — это «ещё не
  // догнал», а не «трек перемотали в начало»: ручная перемотка в ноль
  // сразу выставляет _position в ноль и сюда не попадает.
  Duration _keepPausedPosition(Duration polled) {
    if (!_playing && _position > Duration.zero && polled == Duration.zero) {
      return _position;
    }
    return polled;
  }

  // Играть список с выбранного места: так запускаются библиотека,
  // избранное, плейлист и результаты поиска. Дальше стрелки листают
  // именно этот список.
  void playFrom(List<Track> tracks, int index, {bool autoplay = true}) {
    if (tracks.isEmpty) return;
    _cancelCrossfade();
    _rememberCurrent();
    _queueIsLibrary = false;
    _queue = List<Track>.of(tracks);
    _index = index.clamp(0, _queue.length - 1);
    if (_shuffle) _shuffleHistory.reset(_index, _queue.length);
    _hasPlaybackState = true;
    _canPersist = true;
    _pendingResume = Duration.zero;
    notifyListeners();
    if (autoplay) _playCurrentTrack();
  }

  // Вернуть очередь ко всей библиотеке (например, после поиска).
  void playLibrary({Track? start}) {
    final tracks = _library?.tracks ?? const <Track>[];
    if (tracks.isEmpty) return;
    _cancelCrossfade();
    _rememberCurrent();
    _queueIsLibrary = true;
    _queue = List<Track>.of(tracks);
    final index = start == null
        ? 0
        : _queue.indexWhere((t) => t.id == start.id);
    _index = index < 0 ? 0 : index;
    if (_shuffle) _shuffleHistory.reset(_index, _queue.length);
    _hasPlaybackState = true;
    _canPersist = true;
    _pendingResume = Duration.zero;
    notifyListeners();
    _playCurrentTrack();
  }

  // Запустить строку из «Дальше»: клик по треку в очереди сразу включает
  // его, а не только переставляет. Индекс — позиция в upcomingTracks.
  void playUpcoming(int index) {
    if (_queue.isEmpty) return;
    final indices = _upcomingIndices;
    if (index < 0 || index >= indices.length) return;
    final absolute = indices[index];
    _cancelCrossfade();
    _rememberCurrent();
    _index = _shuffle
        ? _shuffleHistory.adopt(_index, _queue.length, absolute)
        : absolute.clamp(0, _queue.length - 1);
    _hasPlaybackState = true;
    _canPersist = true;
    notifyListeners();
    _playCurrentTrack();
  }

  // Вернуть трек из «Ранее». Если его уже нет в очереди (удалили или
  // сменили список), ставим сразу после текущего — так он снова играет,
  // а не пропадает молча.
  void playHistory(int index) {
    if (index < 0 || index >= _history.length) return;
    final target = _history[index];
    var absolute = _queue.indexWhere((item) => item.id == target.id);
    if (absolute < 0) {
      absolute = (_index + 1).clamp(0, _queue.length);
      _queue.insert(absolute, target);
      _queueIsLibrary = false;
    }
    _cancelCrossfade();
    _rememberCurrent();
    _index = _shuffle
        ? _shuffleHistory.adopt(_index, _queue.length, absolute)
        : absolute.clamp(0, _queue.length - 1);
    _hasPlaybackState = true;
    _canPersist = true;
    notifyListeners();
    _playCurrentTrack();
  }

  // Восстановленный на паузе трек ещё не запускался в этом сеансе, но он
  // уже выбран в очереди. Перед переходом к другому треку запоминаем его
  // как отправную точку, чтобы он попал в «Ранее» при первой же смене.
  void _rememberCurrent() {
    if (_queue.isNotEmpty) _startedTrack ??= track;
  }

  // РЕДАКТИРОВАНИЕ ОЧЕРЕДИ
  // Индексы в диалоге — позиции в списке upcomingTracks, а не в самой
  // очереди: при повторе всего списка хвост зациклен, и строки могут идти
  // не по порядку. Текущий трек всегда остаётся на месте: его ищут по id
  // после перестановки, поэтому сдвиг соседей не сбивает играющий трек.
  void moveUpcoming(int from, int to) {
    if (!canEditQueue) return;
    final indices = _upcomingIndices;
    if (from < 0 || from >= indices.length) return;
    if (to < 0 || to >= indices.length) return;
    if (from == to) return;
    final currentId = _queue.isEmpty ? null : track.id;
    final fromAbs = indices[from];
    final toAbs = indices[to];
    final item = _queue.removeAt(fromAbs);
    var insertAt = toAbs;
    if (fromAbs < insertAt) insertAt--;
    _queue.insert(insertAt.clamp(0, _queue.length), item);
    _restoreIndexById(currentId);
    _queueIsLibrary = false;
    _hasPlaybackState = true;
    _canPersist = true;
    notifyListeners();
    unawaited(persistNow());
  }

  void removeUpcoming(int index) {
    if (!canEditQueue) return;
    final indices = _upcomingIndices;
    if (index < 0 || index >= indices.length) return;
    final absolute = indices[index];
    if (absolute == _index) return;
    final currentId = _queue.isEmpty ? null : track.id;
    _queue.removeAt(absolute);
    _restoreIndexById(currentId);
    _queueIsLibrary = false;
    _hasPlaybackState = true;
    _canPersist = true;
    notifyListeners();
    unawaited(persistNow());
  }

  void _restoreIndexById(String? currentId) {
    if (currentId == null) {
      _index = _index.clamp(0, _queue.length - 1);
      return;
    }
    final found = _queue.indexWhere((item) => item.id == currentId);
    _index = found < 0 ? 0 : found;
  }

  // Если состав очереди изменился, старые индексы истории больше не
  // указывают на те же треки: начинаем случайный круг заново с текущего.
  void _resetShuffleForQueue(List<String> beforeIds) {
    if (!_shuffle) return;
    final after = [for (final item in _queue) item.id];
    if (!listEquals(beforeIds, after)) {
      _cancelCrossfade();
      _shuffleHistory.reset(_index, _queue.length);
    }
  }

  // Библиотека поменялась: очередь библиотеки обновляем целиком, а
  // плейлист/поиск только чистим от удалённых треков.
  void _onLibraryChanged() {
    if (_disposed) return;
    final tracks = _library?.tracks ?? const <Track>[];
    final beforeIds = [for (final item in _queue) item.id];
    final previousCover = _queue.isEmpty ? null : track.cover;
    final previousArtwork = _queue.isEmpty ? null : track.artwork;
    final previousCustom = _queue.isEmpty ? false : track.customCover;
    if (_queueIsLibrary) {
      final currentId = _queue.isEmpty ? null : track.id;
      final index = currentId == null
          ? -1
          : tracks.indexWhere((t) => t.id == currentId);
      // Восстановленная очередь может содержать треки, которых библиотека
      // ещё не видит: на телефоне доступ к папкам выдаётся после первого
      // кадра. Пока библиотека не готова, не затираем очередь и не прыгаем
      // на трек 1. Если же она уже прочитана, а трека в ней нет — трек
      // действительно исчез, и очередь пора заменить.
      if (currentId != null && index < 0 && !(_library?.isReady ?? false)) {
        return;
      }
      _queue = List<Track>.of(tracks);
      _index = index < 0 ? 0 : index;
      _resetShuffleForQueue(beforeIds);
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
    if (index < 0) {
      // Текущий трек исчез из библиотеки (файл удалили). Позиция от него
      // не должна достаться следующему треку: останавливаем звук и
      // начинаем выбранный трек с нуля.
      _cancelCrossfade();
      if (_loaded) unawaited(_player.stop());
      _loaded = false;
      _status = PlaybackStatus.ready;
      _position = Duration.zero;
      _pendingResume = Duration.zero;
      _lastPolledPosition = Duration.zero;
      _duration = _queue.isEmpty
          ? Duration.zero
          : (track.duration ?? Duration.zero);
      _hasPlaybackState = _queue.isNotEmpty;
      _canPersist = true;
      unawaited(persistNow());
    }
    _resetShuffleForQueue(beforeIds);
    if (coverChanged) _loadCoverArt();
    notifyListeners();
  }

  // Случайный порядок и повтор: состояние живёт здесь, поэтому обе кнопки
  // (полный и мини-плеер) и горячие клавиши всегда показывают одно и то же.
  void toggleShuffle() {
    _cancelCrossfade();
    _shuffle = !_shuffle;
    if (_shuffle) _shuffleHistory.reset(_index, _queue.length);
    notifyListeners();
  }

  void setShuffle(bool value) {
    if (_shuffle == value) return;
    _cancelCrossfade();
    _shuffle = value;
    if (_shuffle) _shuffleHistory.reset(_index, _queue.length);
    notifyListeners();
  }

  // Выкл. → весь список → один трек → выкл.
  void cycleRepeat() {
    _cancelCrossfade();
    _repeat = switch (_repeat) {
      PlaybackRepeat.off => PlaybackRepeat.all,
      PlaybackRepeat.all => PlaybackRepeat.one,
      PlaybackRepeat.one => PlaybackRepeat.off,
    };
    notifyListeners();
  }

  void setRepeatMode(PlaybackRepeat mode) {
    if (_repeat == mode) return;
    _cancelCrossfade();
    _repeat = mode;
    notifyListeners();
  }

  // automatic == true — трек закончился сам. Ручное нажатие «следующий»
  // на последнем треке возвращается к началу, даже если повтор выключен.
  void playNext({bool automatic = false}) {
    if (_queue.isEmpty) return;
    _cancelCrossfade();
    final next = _commitNextIndex(automatic: automatic);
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
    _rememberCurrent();
    _index = next;
    notifyListeners();
    _playCurrentTrack();
  }

  void playPrevious() {
    if (_queue.isEmpty) return;
    _cancelCrossfade();
    _rememberCurrent();
    if (_shuffle) {
      // В случайном режиме идём строго по истории прослушивания.
      _index = _shuffleHistory.previous(_queue.length) ?? _index;
    } else {
      _index = previousTrackIndex(
        current: _index,
        length: _queue.length,
        shuffle: false,
      );
    }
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
    _crossfadeTimer?.cancel();
    for (final sub in _durationSubs) {
      sub.cancel();
    }
    for (final sub in _positionSubs) {
      sub.cancel();
    }
    for (final sub in _completeSubs) {
      sub.cancel();
    }
    for (final player in _players) {
      unawaited(player.dispose());
    }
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
