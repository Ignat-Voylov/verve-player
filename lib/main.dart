import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'android_bridge.dart';
import 'app_settings.dart';
import 'app_theme.dart';
import 'intro_screen.dart';
import 'music_library.dart';
import 'playback_controller.dart';
import 'widgets/interface_zoom.dart';
import 'widgets/title_bar.dart';
import 'window_controls.dart';

// Язык и скин читаем до первого кадра: иначе приложение успело бы мигнуть
// тёмной русской версией, а потом перерисоваться.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = AppSettings();
  await settings.load();
  // Канал окна поднимаем до первого кадра: кнопки в своей полосе заголовка
  // должны работать сразу, не дожидаясь заставки.
  unawaited(initWindowControls());
  runApp(PodcastApp(settings: settings));
}

class PodcastApp extends StatefulWidget {
  const PodcastApp({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<PodcastApp> createState() => _PodcastAppState();
}

class _PodcastAppState extends State<PodcastApp>
    with WidgetsBindingObserver {
  // Библиотека создаётся первой: плеер сразу получает её очередь, а меню
  // читает треки, избранное и плейлисты из одного объекта.
  final MusicLibrary _library = MusicLibrary();
  late final PlaybackController _playback = PlaybackController(
    library: _library,
  );
  // Настройки живут рядом с плеером: их меняет вкладка «Настройки», а
  // читает плеер (шаг перемотки) и мини-плеер.
  AppSettings get _settings => widget.settings;

  // Последние применённые полосы: настройки уведомляют о многом, а
  // эквалайзер не нужно дёргать на каждое изменение громкости.
  String _eqApplied = '';
  Timer? _eqDebounce;
  bool _eqActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_syncEqualizer);
    _playback.addListener(_syncEqualizerPlayback);
    // Читаем папку и сохранённое избранное, пока играет заставка.
    // После чтения возвращаем последний трек и позицию (но не запускаем звук).
    unawaited(
      _library.init().then((_) async {
        await _playback.restore();
        await _library.startAutoRefresh();
      }),
    );
    // Разрешение на музыку спрашиваем после первого кадра: диалог должен
    // появиться поверх уже открытого окна.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncEqualizer();
      unawaited(_requestMusicAccess());
    });
  }

  // На Android спрашиваем доступ к аудиофайлам: без него Download и Music
  // не видны. На остальных платформах мост ничего не делает.
  Future<void> _requestMusicAccess() async {
    final granted = await ensureMediaAccess();
    if (!mounted) return;
    _library.setDeviceAccess(granted);
  }

  void _syncEqualizer() {
    // Пока звук не играет, эффект не нужен: не трогаем общий выход
    // телефона, пока пользователь слушает что-то другое.
    if (!_playback.isPlaying) return;
    final bands = _settings.eqBands;
    final key = bands.join(',');
    if (key == _eqApplied) return;
    _eqApplied = key;
    // Ползунок шлёт изменения десятки раз в секунду: отправляем в Android
    // только итоговое положение.
    _eqDebounce?.cancel();
    _eqDebounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(applyEqualizer(bands));
    });
  }

  // Эквалайзер живёт только во время воспроизведения. На паузе отпускаем
  // его, чтобы не окрашивать звук других приложений.
  void _syncEqualizerPlayback() {
    final playing = _playback.isPlaying;
    if (playing == _eqActive) return;
    _eqActive = playing;
    if (playing) {
      _eqApplied = '';
      _syncEqualizer();
    } else {
      _eqDebounce?.cancel();
      unawaited(releaseEqualizer());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) {
      // В фоне не сканируем папки — только при возвращении на экран.
      // Заодно фиксируем позицию: процесс могут выгрузить в любой момент.
      unawaited(_playback.persistNow());
      _library.pauseAutoRefresh();
      return;
    }
    // Вернулись из другого приложения: файл могли скачать, пока нас не было.
    // Если доступ уже запрещён, не показываем диалог повторно — для этого
    // в настройках есть кнопка «Разрешить доступ».
    if (!_library.deviceAccessDenied) unawaited(_requestMusicAccess());
    unawaited(_library.startAutoRefresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_syncEqualizer);
    _playback.removeListener(_syncEqualizerPlayback);
    _eqDebounce?.cancel();
    unawaited(releaseEqualizer());
    _playback.dispose();
    _library.dispose();
    _settings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Смена языка или скина перестраивает всё приложение: цвета читаются
    // из AppColors, а строки — из L10n, поэтому достаточно перерисовать
    // дерево от самого верха.
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: verveTheme(),
        locale: Locale(_settings.language.code),
        supportedLocales: const [Locale("ru"), Locale("en")],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        // Масштаб интерфейса оборачивает все экраны: заставку, меню, плеер и
        // диалоги. Alt + колесо мыши работает в любом месте приложения.
        // Своя полоса заголовка стоит снаружи масштаба — системные кнопки
        // окна не должны расти вместе с текстом.
        builder: (context, child) => AppFrame(
          child: InterfaceZoom(
            settings: _settings,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: IntroScreen(
          playback: _playback,
          settings: _settings,
          library: _library,
        ),
      ),
    );
  }
}
