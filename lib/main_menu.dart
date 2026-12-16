import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'android_bridge.dart';
import 'app_settings.dart';
import 'app_theme.dart';
import 'desktop_drop.dart';
import 'discord/discord_presence.dart';
import 'favorites_view.dart';
import 'hotkeys.dart';
import 'library/audio_store.dart';
import 'library_view.dart';
import 'l10n.dart';
import 'menu_tab.dart';
import 'music_library.dart';
import 'playback_controller.dart';
import 'player_screen.dart';
import 'profile_view.dart';
import 'search_view.dart';
import 'settings_view.dart';
import 'widgets/living_backdrop.dart';
import 'widgets/mini_player.dart';
import 'widgets/side_rail.dart';

// ГЛАВНОЕ МЕНЮ
// Слева — вертикальный ряд вкладок, по центру — содержимое вкладки, внизу —
// мини-плеер. Полноэкранный плеер раскрывается поверх меню и сворачивается
// обратно стрелкой сверху.
class MainMenuScreen extends StatefulWidget {
  const MainMenuScreen({
    super.key,
    required this.playback,
    required this.settings,
    required this.library,
    this.startWithPlayer = false,
  });

  // Контроллер создаётся в PodcastApp: интро успевает всё загрузить.
  final PlaybackController playback;

  // Пользовательские настройки: шаг перемотки, язык, эквалайзер.
  final AppSettings settings;

  // Локальная библиотека: треки, избранное и плейлисты.
  final MusicLibrary library;

  // Открывать сразу плеер или показать меню (по умолчанию — меню).
  final bool startWithPlayer;

  @override
  State<MainMenuScreen> createState() => _MainMenuScreenState();
}

class _MainMenuScreenState extends State<MainMenuScreen>
    with SingleTickerProviderStateMixin {
  PlaybackController get _playback => widget.playback;

  late final AnimationController _playerAnim;
  late bool _playerOpen = widget.startWithPlayer;
  late bool _playerMounted = widget.startWithPlayer;
  MenuTab _tab = MenuTab.search;
  StreamSubscription<void>? _openPlayerSub;

  @override
  void initState() {
    super.initState();
    _playerAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
      value: widget.startWithPlayer ? 1 : 0,
    )..addStatusListener(_onPlayerAnimStatus);
    // Горячие клавиши общие для меню и плеера.
    HardwareKeyboard.instance.addHandler(_handleKey);
    // Нажатие на уведомление или экран блокировки открывает полный плеер.
    // На холодном старте тот же запрос читаем отдельно после первого кадра.
    _openPlayerSub = androidOpenPlayerEvents.listen((_) {
      if (mounted) _openPlayer();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (await consumeAndroidOpenPlayerRequest()) _openPlayer();
    });
    // Статус Discord обновляем при смене трека/паузы и при правке настроек.
    _playback.addListener(_syncDiscord);
    widget.settings.addListener(_syncDiscord);
    _syncDiscord();
    // Файлы из проводника принимаем в любом месте окна.
    attachDesktopDrop(_onDesktopDrop);
  }

  @override
  void dispose() {
    detachDesktopDrop();
    _openPlayerSub?.cancel();
    _playback.removeListener(_syncDiscord);
    widget.settings.removeListener(_syncDiscord);
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _playerAnim.dispose();
    super.dispose();
  }

  // DISCORD RICH PRESENCE
  // Позиция в треке тикает каждую секунду, но сервис отбрасывает повторы:
  // в Discord уходит только смена трека, пауза и перемотка.
  void _syncDiscord() {
    final settings = widget.settings;
    final presence = DiscordPresence.instance;
    presence.configure(
      enabled: settings.discordEnabled,
      clientId: settings.discordClientId,
    );
    if (!settings.discordEnabled) return;
    if (!_playback.hasTrack) {
      presence.setIdle(
        details: "verve",
        state: L10n.t("Ничего не воспроизводится", "Nothing playing"),
      );
      return;
    }
    presence.setNowPlaying(
      title: _playback.track.title,
      artist: _playback.track.artist,
      playing: _playback.isPlaying,
      position: _playback.position,
    );
  }

  // Плеер полностью уехал — убираем его из дерева, чтобы он не рисовался зря.
  void _onPlayerAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_playerOpen && mounted) {
      setState(() => _playerMounted = false);
    }
  }

  // ГОРЯЧИЕ КЛАВИШИ
  // Комбинации берём из настроек, поэтому переназначенные клавиши работают
  // и в меню, и в раскрытом плеере. Удержание повторяет только громкость,
  // перемотку и случайный порядок — пауза и повтор срабатывают один раз.
  bool _handleKey(KeyEvent event) {
    // На телефоне аппаратной клавиатуры нет: горячие клавиши отключены.
    if (isMobilePlatform) return false;
    // В настройках открыто окно записи — клавиши принадлежат ему.
    if (widget.settings.hotkeyRecording) return false;
    // Любой диалог (создание скина, выбор цвета, очередь) забирает клавиши
    // себе: иначе Esc и буквы срабатывали бы за ним.
    if (Navigator.of(context).canPop()) return false;
    // Курсор стоит в текстовом поле: R, S и стрелки должны печататься,
    // а не переключать случайный порядок и повтор.
    if (_typingInTextField()) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final binding = HotkeyBinding.fromEvent(event);
    if (binding == null) return false;
    final action = widget.settings.actionFor(binding);
    if (action == null) return false;
    final repeat = event is KeyRepeatEvent;
    switch (action) {
      case HotkeyAction.playPause:
        if (!repeat) _playback.togglePlay();
        break;
      case HotkeyAction.seekBack:
        _playback.seekBy(-widget.settings.skipStep);
        break;
      case HotkeyAction.seekForward:
        _playback.seekBy(widget.settings.skipStep);
        break;
      case HotkeyAction.volumeUp:
        _playback.setVolume(_playback.volume + 0.05);
        break;
      case HotkeyAction.volumeDown:
        _playback.setVolume(_playback.volume - 0.05);
        break;
      case HotkeyAction.shuffle:
        if (!repeat) _playback.toggleShuffle();
        break;
      case HotkeyAction.repeat:
        if (!repeat) _playback.cycleRepeat();
        break;
      case HotkeyAction.collapse:
        if (repeat) break;
        // Esc принадлежит открытому диалогу (редактор, обложка, запись
        // клавиши): в этом случае не трогаем плеер за ним.
        if (!_playerOpen || Navigator.of(context).canPop()) return false;
        _closePlayer();
        break;
    }
    return true;
  }

  // Фокус внутри текстового поля: буквы и стрелки принадлежат полю ввода,
  // а не глобальным горячим клавишам. EditableText — общий предок TextField
  // и TextFormField, поэтому проверки достаточно для любых полей.
  bool _typingInTextField() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  // ПЕРЕТАСКИВАНИЕ ФАЙЛОВ
  // Раннер присылает пути; всё остальное делает та же библиотека, что и
  // кнопка «Добавить музыку»: копирует файлы в музыкальную папку.
  Future<void> _onDesktopDrop(List<String> paths) async {
    final picked = <PickedAudio>[];
    for (final path in paths) {
      final name = p.basename(path);
      if (isAudioFile(name)) picked.add(PickedAudio(name: name, path: path));
    }
    if (picked.isEmpty) {
      _toast(
        L10n.t(
          "Это не аудиофайлы. Поддерживаются MP3, WAV, M4A, AAC, FLAC, OGG и OPUS.",
          "These are not audio files. Supported: MP3, WAV, M4A, AAC, FLAC, "
              "OGG and OPUS.",
        ),
      );
      return;
    }
    final added = await widget.library.addPicked(picked);
    if (!mounted) return;
    _toast(
      added > 0
          ? L10n.t("Добавлено треков: $added", "Tracks added: $added")
          : L10n.t("Не удалось добавить файлы", "Could not add the files"),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.surface,
        content: Text(
          message,
          style: TextStyle(color: AppColors.ink, fontSize: 12.5),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openPlayer() {
    if (_playerOpen) return;
    setState(() {
      _playerMounted = true;
      _playerOpen = true;
    });
    // На телефоне карточка едет снизу линейно, чтобы совпадать с пальцем;
    // на компьютере оставляем прежнее мягкое появление.
    if (isMobilePlatform) {
      _playerAnim.animateTo(
        1,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    } else {
      _playerAnim.forward();
    }
  }

  void _closePlayer() {
    if (!_playerOpen) return;
    setState(() => _playerOpen = false);
    if (isMobilePlatform) {
      _playerAnim.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInCubic,
      );
    } else {
      _playerAnim.reverse();
    }
  }

  // Свайп вниз по открытому плееру: ведём анимацию за пальцем, чтобы
  // карточка уезжала плавно, а не «прыгала» после жеста.
  void _dragPlayerCollapse(double progress) {
    if (!_playerMounted && mounted) setState(() => _playerMounted = true);
    _playerAnim.value = (1 - progress).clamp(0.0, 1.0);
  }

  // Отпустили палец: либо сворачиваем, либо возвращаем плеер на место.
  void _endPlayerDrag(bool collapse) {
    if (collapse) {
      _closePlayer();
    } else if (mounted) {
      setState(() => _playerOpen = true);
      _playerAnim.animateTo(
        1,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  // Свайп вверх по мини-плееру: раскрываем полноэкранный плеер прямо под
  // пальцем. Полный плеер монтируется сразу, но остаётся за нижним краем.
  void _dragMiniExpand(double progress) {
    final value = progress.clamp(0.0, 1.0);
    if (!_playerMounted || !_playerOpen) {
      setState(() {
        _playerMounted = true;
        _playerOpen = true;
      });
    }
    _playerAnim.value = value;
  }

  void _endMiniExpand(bool open) {
    if (!open) {
      _closePlayer();
      return;
    }
    if (!_playerOpen && mounted) setState(() => _playerOpen = true);
    _playerAnim.animateTo(
      1,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  // КНОПКА «НАЗАД» НА ТЕЛЕФОНЕ
  // В полном плеере она сначала возвращает мини-плеер. Если плеер уже
  // свёрнут, приложение уходит в фон, а музыка продолжает играть —
  // закрывать процесс из-за одного нажатия нельзя.
  void _handleBack() {
    if (_playerOpen) {
      _closePlayer();
      return;
    }
    if (isAndroidPlatform) unawaited(moveTaskToBack());
  }

  void _selectTab(MenuTab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
  }

  @override
  Widget build(BuildContext context) {
    // Смена скина или языка приходит из настроек: перерисовываем всё меню
    // вместе с открытым плеером, чтобы новые цвета применились сразу.
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => PopScope<Object?>(
        // Системная «назад» не должна закрывать приложение: сначала
        // сворачиваем плеер, потом уводим задачу в фон.
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _handleBack();
        },
        child: Scaffold(
          backgroundColor: AppColors.background,
          body: AnimatedBuilder(
            animation: _playerAnim,
            builder: (context, _) {
              final t = _playerAnim.value;
              // На телефоне затемнение меню привязано к пальцу и идёт
              // линейно; на компьютере сохраняем прежнюю мягкую кривую.
              final menuT = isMobilePlatform
                  ? t
                  : Curves.easeInOutCubic.transform(t);
              return Stack(
                children: [
                  // Меню остаётся в дереве даже под полностью раскрытым
                  // плеером: иначе при свёртке список создавался заново и
                  // прокрутка библиотеки прыгала к первым трекам. Offstage
                  // убирает лишнюю отрисовку, но сохраняет состояние.
                  Positioned.fill(
                    key: const ValueKey('menu-layer'),
                    child: Offstage(
                      offstage: t >= 1,
                      child: IgnorePointer(
                        ignoring: _playerOpen,
                        child: TickerMode(
                          enabled: !_playerOpen,
                          child: Opacity(
                            opacity: (1 - menuT) * (1 - menuT),
                            child: _menuLayer(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_playerMounted) _playerLayer(t),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // Содержимое вкладки. Ключ по вкладке нужен AnimatedSwitcher'у, чтобы
  // старый экран уходил, а новый появлялся с лёгким затемнением.
  Widget _tabView() {
    switch (_tab) {
      case MenuTab.search:
        return SearchView(
          key: ValueKey(_tab),
          library: widget.library,
          playback: _playback,
        );
      case MenuTab.favorites:
        return FavoritesView(
          key: ValueKey(_tab),
          library: widget.library,
          playback: _playback,
        );
      case MenuTab.library:
        return LibraryView(
          key: ValueKey(_tab),
          library: widget.library,
          playback: _playback,
          settings: widget.settings,
        );
      case MenuTab.profile:
        return ProfileView(
          key: ValueKey(_tab),
          library: widget.library,
          playback: _playback,
        );
      case MenuTab.settings:
        return SettingsView(
          key: ValueKey(_tab),
          playback: _playback,
          settings: widget.settings,
          library: widget.library,
        );
    }
  }

  Widget _menuLayer() {
    // Телефон определяем по ширине: 700 — тот же порог, что и у логотипа.
    final compact = MediaQuery.sizeOf(context).width < 700;
    return Stack(
      children: [
        // Живой фон общий для меню и плеера. Переключатель в настройках
        // оставляет ровный фон скина, если свечение не нужно. Слот в Stack
        // остаётся на месте всегда: иначе соседние дети сдвигаются по
        // индексам, и всё меню пересоздаётся с потерей прокрутки.
        Positioned.fill(
          child: widget.settings.backgroundGradient
              ? ListenableBuilder(
                  listenable: _playback,
                  builder: (context, _) => LivingBackdrop(
                    image: _playback.coverArt?.image,
                    playing: _playback.isPlaying,
                  ),
                )
              : const SizedBox.shrink(),
        ),
        Positioned.fill(
          child: SafeArea(child: compact ? _compactMenu() : _wideMenu()),
        ),
      ],
    );
  }

  // Широкое окно: вкладки слева, содержимое по центру, мини-плеер внизу.
  Widget _wideMenu() {
    // Низкое окно — телефон в альбомной ориентации. Мини-плеер там
    // становится компактным и прижимается к низу, чтобы список не оставался
    // с парой видимых строк.
    final height = MediaQuery.sizeOf(context).height;
    final short = height < 560;
    final miniBottom = short ? 12.0 : 26.0;
    final contentBottom = short ? 80.0 : 132.0;
    return Stack(
      children: [
        // Вкладки слева, по центру по вертикали.
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          child: SideRail(selected: _tab, onSelect: _selectTab),
        ),
        // Содержимое выбранной вкладки.
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(
              left: 96,
              right: 24,
              bottom: contentBottom,
            ),
            child: _tabSwitcher(),
          ),
        ),
        // Мини-плеер внизу по центру.
        Positioned(
          left: 0,
          right: 0,
          bottom: miniBottom,
          child: MiniPlayer(
            controller: _playback,
            onExpand: _openPlayer,
            onExpandDrag: _dragMiniExpand,
            onExpandDragEnd: _endMiniExpand,
            compact: short,
          ),
        ),
        // В альбомной ориентации телефона боковой рельс занимает почти всю
        // высоту, и логотип в углу наезжает на нижнюю кнопку — прячем его.
        if (!short) Positioned(left: 30, bottom: 28, child: _Wordmark()),
      ],
    );
  }

  // Телефон: вкладки уехали вниз, мини-плеер стоит над ними. Ширину не
  // тратим на боковой рельс, а снизу оставляем место под панель и плеер,
  // чтобы последние строки списка не прятались за ними.
  Widget _compactMenu() {
    // Панель вкладок чуть приподнята над системным жестом, а мини-плеер
    // стоит над ней с прежним зазором.
    const railBottom = 8.0;
    const miniBottom = railBottom + BottomRail.height + 10;
    const miniHeight = 100.0;
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              16,
              8,
              16,
              miniBottom + miniHeight + 8,
            ),
            child: _tabSwitcher(),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: miniBottom,
          child: MiniPlayer(
            controller: _playback,
            onExpand: _openPlayer,
            onExpandDrag: _dragMiniExpand,
            onExpandDragEnd: _endMiniExpand,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: railBottom,
          child: BottomRail(selected: _tab, onSelect: _selectTab),
        ),
      ],
    );
  }

  Widget _tabSwitcher() => AnimatedSwitcher(
    duration: const Duration(milliseconds: 180),
    child: _tabView(),
  );

  // На телефоне плеер выезжает снизу: смещение привязано к высоте экрана,
  // поэтому карточка следует за пальцем и при раскрытии, и при сворачивании.
  // На компьютере оставляем прежнее появление — лёгкий подъём и масштаб.
  Widget _playerLayer(double t) {
    final height = MediaQuery.sizeOf(context).height;
    final player = PlayerScreen(
      controller: _playback,
      showBackdrop: widget.settings.backgroundGradient,
      onCollapse: _closePlayer,
      onCollapseDrag: _dragPlayerCollapse,
      onCollapseDragEnd: _endPlayerDrag,
    );
    return Positioned.fill(
      key: const ValueKey('player-layer'),
      child: IgnorePointer(
        ignoring: !_playerOpen,
        child: isMobilePlatform
            ? Transform.translate(
                offset: Offset(0, height * (1 - t)),
                child: player,
              )
            : Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, 60 * (1 - t)),
                  child: Transform.scale(scale: 0.97 + 0.03 * t, child: player),
                ),
              ),
      ),
    );
  }
}

// Логотип в углу меню.
class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    return Text(
      'verve',
      style: TextStyle(
        color: AppColors.purple.withValues(alpha: 0.9),
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: 7,
      ),
    );
  }
}
