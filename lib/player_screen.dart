import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cover_palette.dart';
import 'l10n.dart';
import 'playback_controller.dart';
import 'playback_order.dart';
import 'track.dart';
import 'widgets/cover_glow.dart';
import 'widgets/living_backdrop.dart';
import 'widgets/seek_bar.dart';
import 'widgets/sprite_button.dart';
import 'widgets/track_cover.dart';
import 'widgets/volume_control.dart';

// ПОЛНОЭКРАННЫЙ ПЛЕЕР
// Всё состояние живёт в PlaybackController, поэтому свёртка в мини-плеер
// не останавливает трек. Стрелка сверху по центру уводит в меню.
// Горячие клавиши обрабатывает MainMenuScreen: они общие для меню и плеера.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.controller,
    required this.onCollapse,
    this.onCollapseDrag,
    this.onCollapseDragEnd,
    this.showBackdrop = true,
  });

  final PlaybackController controller;
  final VoidCallback onCollapse;

  // Градиентный фон из обложки: выключается в настройках.
  final bool showBackdrop;

  // Свайп вниз: progress 0 — плеер открыт, 1 — полностью уехал вниз.
  final ValueChanged<double>? onCollapseDrag;
  final ValueChanged<bool>? onCollapseDragEnd;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  double _dragDistance = 0;
  Offset? _dragStart;
  Offset? _lastPoint;
  Duration? _lastTime;
  int? _dragPointer;
  bool _dragActive = false;
  double _dragVelocity = 0;
  double _dragHeight = 1;

  // На телефоне жест сворачивания важнее прокрутки; на компьютере
  // прокрутка остаётся, потому что там жест — это мышь, а не палец.
  bool get _touchPlatform =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  String _formatTime(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    return "${duration.inMinutes}:${twoDigits(duration.inSeconds.remainder(60))}";
  }

  // СВАЙП ВНИЗ
  // Listener видит события указателя даже там, где их обрабатывают кнопки
  // или прокрутка. Поэтому жест работает в любом месте плеера, а не только
  // на пустом фоне. Начинаем только при явном вертикальном движении вниз:
  // обычное нажатие и горизонтальная перемотка плеер не сворачивают.
  void _handlePointerDown(PointerDownEvent event) {
    if (widget.onCollapseDrag == null || _dragPointer != null) return;
    _dragPointer = event.pointer;
    _dragHeight = (context.size?.height ?? MediaQuery.sizeOf(context).height)
        .clamp(1.0, double.infinity);
    _dragStart = event.position;
    _lastPoint = event.position;
    _lastTime = event.timeStamp;
    _dragDistance = 0;
    _dragVelocity = 0;
    _dragActive = false;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final start = _dragStart;
    if (event.pointer != _dragPointer || start == null) return;
    final dx = event.position.dx - start.dx;
    final dy = event.position.dy - start.dy;
    final last = _lastPoint;
    final lastTime = _lastTime;
    if (last != null && lastTime != null) {
      final micros = (event.timeStamp - lastTime).inMicroseconds;
      if (micros > 0) {
        _dragVelocity = (event.position.dy - last.dy) / micros * 1000000;
      }
    }
    _lastPoint = event.position;
    _lastTime = event.timeStamp;
    if (!_dragActive) {
      if (dy < 10 || dy < dx.abs()) return;
      _dragActive = true;
    }
    _dragDistance = dy < 0 ? 0 : dy;
    widget.onCollapseDrag!((_dragDistance / _dragHeight).clamp(0.0, 1.0));
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _dragPointer) return;
    final started = _dragActive;
    final close =
        started && (_dragDistance > _dragHeight * 0.10 || _dragVelocity > 500);
    _resetDrag();
    if (started) widget.onCollapseDragEnd?.call(close);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _dragPointer) return;
    final started = _dragActive;
    _resetDrag();
    if (started) widget.onCollapseDragEnd?.call(false);
  }

  void _resetDrag() {
    _dragPointer = null;
    _dragStart = null;
    _lastPoint = null;
    _lastTime = null;
    _dragDistance = 0;
    _dragActive = false;
    _dragVelocity = 0;
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.background,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final playback = widget.controller;
          final palette =
              playback.coverArt?.palette ?? AppColors.accentCoverPalette;
          return LayoutBuilder(
            builder: (context, constraints) {
              // В минимальном окне 835×610 обычная раскладка не влезает по
              // высоте. Сжимаем обложку и отступы, но порядок кнопок и
              // полоса перемотки остаются на месте.
              final metrics = _PlayerMetrics.forHeight(constraints.maxHeight);
              return Stack(
                children: [
                  // Живой фон: размытая и окрашенная обложка, медленно «дышит».
                  // Слот занимает место всегда: при выключенном градиенте
                  // остаётся прозрачная заглушка без пересоздания содержимого.
                  Positioned.fill(
                    child: widget.showBackdrop
                        ? LivingBackdrop(
                            image: playback.coverArt?.image,
                            playing: playback.isPlaying,
                          )
                        : const SizedBox.shrink(),
                  ),
                  SafeArea(
                    child: LayoutBuilder(
                      builder: (context, safe) {
                        // Прежняя центрированная раскладка: обложка и текст
                        // стоят по центру свободного места. Внизу — полоса,
                        // время и кнопки. На телефоне вертикальная полоска
                        // громкости живёт в оверлее рядом с динамиком.
                        final Widget centered = SingleChildScrollView(
                          // На телефоне вертикальный жест принадлежит
                          // сворачиванию плеера, а не прокрутке. Иначе
                          // ScrollView выигрывает арену жестов и свайп вниз
                          // не срабатывает даже при пустом месте на экране.
                          // На компьютере прокрутка остаётся: там жест
                          // мышью не должен ломать маленькое окно.
                          physics:
                              widget.onCollapseDrag == null || !_touchPlatform
                              ? null
                              : const NeverScrollableScrollPhysics(),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: safe.maxHeight,
                            ),
                            child: Padding(
                              padding: EdgeInsets.only(top: metrics.topPadding),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _statusLine(playback, metrics),
                                  SizedBox(height: metrics.gapStatus),
                                  _cover(palette, metrics),
                                  SizedBox(height: metrics.gapCover),
                                  _trackTitle(playback.track, metrics),
                                  SizedBox(height: metrics.gapTitle),
                                  _seekBar(playback, metrics),
                                  _timeLabels(playback, metrics),
                                  SizedBox(height: metrics.gapControls),
                                  _controls(playback, metrics),
                                  SizedBox(height: metrics.bottomGap),
                                ],
                              ),
                            ),
                          ),
                        );
                        // Свайп вниз в любом месте плеера ведёт свёртку за
                        // пальцем. Прокрутка на телефоне отключена, а
                        // Listener не участвует в арене жестов, поэтому
                        // движение всегда доходит до обработчика.
                        final Widget body = widget.onCollapseDrag == null
                            ? centered
                            : Listener(
                                behavior: HitTestBehavior.translucent,
                                onPointerDown: _handlePointerDown,
                                onPointerMove: _handlePointerMove,
                                onPointerUp: _handlePointerUp,
                                onPointerCancel: _handlePointerCancel,
                                child: centered,
                              );
                        return Stack(
                          children: [
                            Positioned.fill(child: body),
                            // Стрелка «свернуть» — сверху по центру. Строка
                            // состояния начинается ниже зарезервированной
                            // полосы (topPadding), поэтому они не пересекаются.
                            Positioned(
                              top: 6,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: _CollapseButton(
                                  onTap: widget.onCollapse,
                                ),
                              ),
                            ),
                            // Что сыграет дальше: порядок с учётом повтора и
                            // случайного режима.
                            Positioned(
                              top: 4,
                              right: 10,
                              child: _QueueButton(
                                onTap: () => _openQueue(playback),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _statusLine(PlaybackController playback, _PlayerMetrics metrics) =>
      Text(
        playback.statusText,
        style: TextStyle(
          color: AppColors.ink,
          fontSize: metrics.statusFontSize,
        ),
      );

  Widget _cover(CoverPalette palette, _PlayerMetrics metrics) {
    final playback = widget.controller;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: L10n.t("Посмотреть обложку крупнее", "View the cover larger"),
        waitDuration: const Duration(milliseconds: 600),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _openCover(playback),
          child: Stack(
            alignment: Alignment.center,
            children: [
              CoverGlow(
                palette: palette,
                playing: playback.isPlaying,
                size: metrics.coverSize,
              ),
              TrackCover(
                cover: playback.track.cover,
                artwork: playback.track.artwork,
                preferCover: playback.track.customCover,
                size: metrics.coverSize,
                radius: metrics.coverSize > 200 ? 20 : 16,
                fallbackIconSize: metrics.coverSize * 0.46,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Увеличенная обложка поверх плеера: как аватар в Discord. Затемнение
  // закрывается кликом в любом месте, Esc обрабатывает сама система.
  Future<void> _openCover(PlaybackController playback) async {
    if (!playback.hasTrack) return;
    final track = playback.track;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: L10n.t("Закрыть обложку", "Close cover"),
      barrierColor: Colors.black.withValues(alpha: 0.82),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final media = MediaQuery.sizeOf(dialogContext);
        final side = (media.shortestSide * 0.68).clamp(180.0, 560.0);
        // Обложка рисуется вне Scaffold, поэтому оборачиваем в прозрачный
        // Material: без него Text показывается отладочным жёлтым подчёркиванием.
        return Material(
          color: Colors.transparent,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(dialogContext).pop(),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x99000000),
                          blurRadius: 42,
                          offset: Offset(0, 14),
                        ),
                      ],
                    ),
                    child: TrackCover(
                      cover: track.cover,
                      artwork: track.artwork,
                      preferCover: track.customCover,
                      size: side,
                      radius: 24,
                      fallbackIconSize: side * 0.3,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    L10n.t("Нажмите, чтобы закрыть", "Click to close"),
                    style: TextStyle(
                      color: AppColors.inkDim.withValues(alpha: 0.7),
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  // ОЧЕРЕДЬ
  // Показывает текущий трек и реальный порядок следующих: соседей по
  // списку, остаток случайного круга или повтор одного трека.
  Future<void> _openQueue(PlaybackController playback) async {
    if (!playback.hasTrack) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.surface,
          content: Text(
            L10n.t("Очередь пока пуста", "The queue is empty"),
            style: TextStyle(color: AppColors.ink),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _QueueDialog(controller: playback),
    );
  }

  Widget _trackTitle(Track track, _PlayerMetrics metrics) => Column(
    children: [
      Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: AppColors.ink,
          fontSize: metrics.titleFontSize,
          fontWeight: FontWeight.bold,
        ),
      ),
      SizedBox(height: metrics.titleGap),
      Text(
        track.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: AppColors.inkDim,
          fontSize: metrics.artistFontSize,
        ),
      ),
    ],
  );

  // ПОЛОСА ТРЕКА (авторские картинки: пустая и заполненная)
  Widget _seekBar(PlaybackController playback, _PlayerMetrics metrics) =>
      Padding(
        padding: EdgeInsets.symmetric(horizontal: metrics.sidePadding),
        child: SeekBar(
          position: playback.position,
          duration: playback.duration,
          onSeek: playback.seekTo,
          onSeekEnd: playback.finishSeek,
          emptyImage: playback.emptyTrackImage,
          filledImage: playback.filledTrackImage,
          thumbImage: playback.thumbImage,
        ),
      );

  Widget _timeLabels(PlaybackController playback, _PlayerMetrics metrics) =>
      Padding(
        padding: EdgeInsets.only(
          left: metrics.sidePadding,
          right: metrics.sidePadding,
          top: 6,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _timeText(playback.position),
            _timeText(playback.duration),
          ],
        ),
      );

  Widget _timeText(Duration value) => Text(
    _formatTime(value),
    style: TextStyle(color: AppColors.ink, fontSize: 12),
  );

  // КНОПКИ УПРАВЛЕНИЯ (спрайтовые анимации: один проигрыш, затем кадр 0)
  // Порядок как в обычных плеерах: повтор, случайный трек, предыдущий,
  // пауза, следующий, громкость. Повтор и случайный — иконки, потому что
  // у них есть выключенное состояние, которое спрайт не показывает.
  Widget _controls(PlaybackController playback, _PlayerMetrics metrics) =>
      SizedBox(
        height: metrics.controlHeight,
        // На узких экранах (телефон) ряд кнопок шире окна. FittedBox ужимает
        // его целиком: порядок repeat → shuffle → prev → play → next → volume
        // сохраняется, а полоса больше не вылезает за край. Боковые отступы
        // те же, что у полосы перемотки, — кнопки не липнут к краям экрана.
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: metrics.sidePadding),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ToggleButton(
                  icon: playback.repeatOne
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  active: playback.repeatEnabled,
                  tooltip: _repeatTooltip(playback),
                  onTap: playback.cycleRepeat,
                  size: metrics.toggleSize,
                  iconSize: metrics.toggleIconSize,
                ),
                SizedBox(width: metrics.toggleGap),
                _ToggleButton(
                  icon: Icons.shuffle_rounded,
                  active: playback.shuffle,
                  tooltip: playback.shuffle
                      ? L10n.t(
                          "Случайный порядок включён: треки идут вперемешку",
                          "Shuffle is on: tracks play in random order",
                        )
                      : L10n.t(
                          "Случайный порядок выключен: треки идут по списку",
                          "Shuffle is off: tracks play in list order",
                        ),
                  onTap: playback.toggleShuffle,
                  size: metrics.toggleSize,
                  iconSize: metrics.toggleIconSize,
                ),
                SizedBox(width: metrics.navLeadingGap),
                SpriteButton(
                  sprite: 'previous.png',
                  frames: 8,
                  size: metrics.navSize,
                  onTap: playback.playPrevious,
                ),
                SizedBox(width: metrics.playGap),
                PlayPauseButton(
                  isPlaying: playback.isPlaying,
                  size: metrics.playSize,
                  onTap: playback.togglePlay,
                ),
                SizedBox(width: metrics.playGap),
                SpriteButton(
                  sprite: 'next.png',
                  frames: 8,
                  size: metrics.navSize,
                  onTap: playback.playNext,
                ),
                SizedBox(width: metrics.afterNextGap),
                VolumeControl(
                  volume: playback.volume,
                  onChanged: playback.setVolume,
                ),
                // Слева от play/pause две кнопки-переключателя, справа только
                // громкость. Отступ выравнивает центр, чтобы большая кнопка
                // осталась посередине.
                SizedBox(
                  // На телефоне зона нажатия динамика шире на 16 px, поэтому
                  // правый отступ уменьшаем на столько же — play/pause остаётся
                  // ровно по центру ряда.
                  width:
                      metrics.trailingGap -
                      (volumeUsesTouch
                          ? volumeTouchHitSize - volumeDesktopHitSize
                          : 0),
                ),
              ],
            ),
          ),
        ),
      );

  String _repeatTooltip(PlaybackController playback) {
    return switch (playback.repeatMode) {
      PlaybackRepeat.off => L10n.t(
        "Повтор выключен: после последнего трека музыка остановится",
        "Repeat is off: playback stops after the last track",
      ),
      PlaybackRepeat.all => L10n.t(
        "Повтор всего списка: после последнего трека снова первый",
        "Repeat all: the first track follows the last one",
      ),
      PlaybackRepeat.one => L10n.t(
        "Повтор одного трека: он играет снова и снова",
        "Repeat one: the same track keeps playing",
      ),
    };
  }
}

// Размеры раскладки плеера. В обычном окне всё крупное, а в минимальном
// (835×610) обложка и отступы сжимаются, чтобы кнопки не обрезались.
// Порядок элементов при этом не меняется. Верхний отступ у обоих режимов
// резервирует полосу под стрелку сворачивания.
class _PlayerMetrics {
  const _PlayerMetrics({
    required this.topPadding,
    required this.coverSize,
    required this.gapStatus,
    required this.gapCover,
    required this.gapTitle,
    required this.gapControls,
    required this.bottomGap,
    required this.statusFontSize,
    required this.titleFontSize,
    required this.artistFontSize,
    required this.titleGap,
    required this.sidePadding,
    required this.controlHeight,
    required this.playSize,
    required this.navSize,
    required this.toggleSize,
    required this.toggleIconSize,
    required this.toggleGap,
    required this.navLeadingGap,
    required this.playGap,
    required this.afterNextGap,
    required this.trailingGap,
  });

  factory _PlayerMetrics.forHeight(double height) {
    // Альбомная ориентация телефона: сюда не влезает даже компактная
    // раскладка, а прокручивать плеер до кнопок неудобно. Ужимаем обложку
    // и отступы сильнее, чтобы play/pause был виден сразу.
    if (height < 520) {
      return const _PlayerMetrics(
        topPadding: 44,
        coverSize: 120,
        gapStatus: 6,
        gapCover: 6,
        gapTitle: 4,
        gapControls: 6,
        bottomGap: 2,
        statusFontSize: 13,
        titleFontSize: 18,
        artistFontSize: 13,
        titleGap: 2,
        sidePadding: 24,
        controlHeight: 48,
        playSize: 48,
        navSize: 38,
        toggleSize: 30,
        toggleIconSize: 17,
        toggleGap: 4,
        navLeadingGap: 8,
        playGap: 14,
        afterNextGap: 8,
        // Слева от play/pause: 30 + 4 + 30 + 8 + 38 + 14 = 124, справа:
        // 14 + 38 + 8 + 28 (громкость) + 36. Центр совпадает.
        trailingGap: 36,
      );
    }
    // Обычная раскладка вместе с полосой под стрелку занимает около 660
    // логических пикселей (обложка 250, подписи, полоса перемотки, кнопки).
    // Если места меньше 670, включаем компактный режим — иначе низ экрана
    // обрезался бы.
    final compact = height < 670;
    if (!compact) {
      return const _PlayerMetrics(
        topPadding: 52,
        coverSize: 250,
        gapStatus: 40,
        gapCover: 40,
        gapTitle: 22,
        gapControls: 30,
        bottomGap: 8,
        statusFontSize: 18,
        titleFontSize: 24,
        artistFontSize: 16,
        titleGap: 8,
        sidePadding: 32,
        controlHeight: 72,
        playSize: 72,
        navSize: 56,
        toggleSize: 40,
        toggleIconSize: 21,
        toggleGap: 8,
        navLeadingGap: 18,
        playGap: 30,
        afterNextGap: 16,
        trailingGap: 62,
      );
    }
    return const _PlayerMetrics(
      topPadding: 52,
      coverSize: 210,
      gapStatus: 16,
      gapCover: 16,
      gapTitle: 10,
      gapControls: 14,
      bottomGap: 4,
      statusFontSize: 15,
      titleFontSize: 20,
      artistFontSize: 14,
      titleGap: 4,
      sidePadding: 24,
      controlHeight: 58,
      playSize: 58,
      navSize: 44,
      toggleSize: 34,
      toggleIconSize: 19,
      toggleGap: 6,
      navLeadingGap: 10,
      playGap: 18,
      afterNextGap: 10,
      // Слева от play/pause: 34 + 6 + 34 + 10, справа: 10 + 28 (громкость).
      // Разница выравнивает большую кнопку по центру ряда.
      trailingGap: 46,
    );
  }

  final double topPadding;
  final double coverSize;
  final double gapStatus;
  final double gapCover;
  final double gapTitle;
  final double gapControls;
  final double bottomGap;
  final double statusFontSize;
  final double titleFontSize;
  final double artistFontSize;
  final double titleGap;
  final double sidePadding;
  final double controlHeight;
  final double playSize;
  final double navSize;
  final double toggleSize;
  final double toggleIconSize;
  final double toggleGap;
  final double navLeadingGap;
  final double playGap;
  final double afterNextGap;
  final double trailingGap;
}

// Кнопка-переключатель (повтор, случайный порядок): подсвечивается, когда
// режим включён, и остаётся приглушённой, когда выключен.
class _ToggleButton extends StatefulWidget {
  const _ToggleButton({
    required this.icon,
    required this.active,
    required this.tooltip,
    required this.onTap,
    this.size = 40,
    this.iconSize = 21,
  });

  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  @override
  State<_ToggleButton> createState() => _ToggleButtonState();
}

class _ToggleButtonState extends State<_ToggleButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: active
                  ? AppColors.purple.withValues(alpha: 0.18)
                  : _hover
                  ? AppColors.surface
                  : Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                color: active
                    ? AppColors.purple.withValues(alpha: 0.7)
                    : _hover
                    ? AppColors.purple.withValues(alpha: 0.45)
                    : AppColors.border.withValues(alpha: 0.55),
              ),
            ),
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: active
                  ? AppColors.purpleLight
                  : _hover
                  ? AppColors.ink
                  : AppColors.inkDim,
            ),
          ),
        ),
      ),
    );
  }
}

// Кнопка «свернуть плеер»: круглая, со стрелкой вниз.
class _CollapseButton extends StatefulWidget {
  const _CollapseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CollapseButton> createState() => _CollapseButtonState();
}

class _CollapseButtonState extends State<_CollapseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: L10n.t("Свернуть плеер", "Collapse player"),
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _hover ? AppColors.surface : Colors.transparent,
              shape: BoxShape.circle,
              border: Border.all(
                color: _hover
                    ? AppColors.purple.withValues(alpha: 0.55)
                    : AppColors.border.withValues(alpha: 0.5),
              ),
            ),
            child: Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 26,
              color: _hover ? AppColors.ink : AppColors.inkDim,
            ),
          ),
        ),
      ),
    );
  }
}

class _QueueButton extends StatefulWidget {
  const _QueueButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_QueueButton> createState() => _QueueButtonState();
}

class _QueueButtonState extends State<_QueueButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: L10n.t("Что сыграет дальше", "What plays next"),
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            decoration: BoxDecoration(
              color: _hover
                  ? AppColors.purple.withValues(alpha: 0.28)
                  : AppColors.surface.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: _hover
                    ? AppColors.purpleLight
                    : AppColors.purple.withValues(alpha: 0.55),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.queue_music_rounded,
                  size: 23,
                  color: _hover ? AppColors.ink : AppColors.purpleLight,
                ),
                const SizedBox(width: 7),
                Text(
                  L10n.t("Очередь", "Queue"),
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ОКНО ОЧЕРЕДИ
// Живёт на тех же данных, что и плеер, поэтому список обновляется сам,
// когда трек меняется или включается повтор.
class _QueueDialog extends StatelessWidget {
  const _QueueDialog({required this.controller});

  final PlaybackController controller;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 460, maxHeight: maxHeight),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final upcoming = controller.upcomingTracks;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 15, 8, 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.queue_music_rounded,
                        size: 20,
                        color: AppColors.purple,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              L10n.t("Очередь", "Queue"),
                              style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _queueModeLabel(controller),
                              style: TextStyle(
                                color: AppColors.inkDim,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: L10n.t("Закрыть", "Close"),
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 19,
                          color: AppColors.inkDim,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: AppColors.border),
                if (controller.historyTracks.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 10, 4),
                    child: Text(
                      L10n.t("Ранее", "Played"),
                      style: TextStyle(
                        color: AppColors.inkDim,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 148),
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                      itemCount: controller.historyTracks.length,
                      itemBuilder: (context, index) {
                        final history = controller.historyTracks;
                        return Padding(
                          padding: EdgeInsets.only(top: index == 0 ? 0 : 2),
                          child: _QueueRow(
                            track: history[index],
                            label: "•",
                            onTap: () => controller.playHistory(index),
                          ),
                        );
                      },
                    ),
                  ),
                  Divider(height: 1, color: AppColors.border),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                  child: _QueueRow(
                    track: controller.track,
                    label: L10n.t("Сейчас", "Now"),
                    current: true,
                  ),
                ),
                if (upcoming.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 10, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            L10n.t("Дальше", "Next"),
                            style: TextStyle(
                              color: AppColors.inkDim,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        if (controller.canEditQueue)
                          Text(
                            L10n.t(
                              "Тяните строку вверх или вниз · свайп влево — убрать",
                              "Drag a row up or down · swipe left to remove",
                            ),
                            style: TextStyle(
                              color: AppColors.inkDim.withValues(alpha: 0.8),
                              fontSize: 9.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                Flexible(
                  child: upcoming.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                          child: Text(
                            _queueEmptyLabel(controller),
                            style: TextStyle(
                              color: AppColors.inkDim,
                              fontSize: 12,
                              height: 1.4,
                            ),
                          ),
                        )
                      : controller.canEditQueue
                      ? ReorderableListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                          itemCount: upcoming.length,
                          buildDefaultDragHandles: false,
                          onReorderItem: (oldIndex, newIndex) {
                            controller.moveUpcoming(oldIndex, newIndex);
                          },
                          itemBuilder: (context, index) =>
                              _queueItem(context, index, upcoming[index]),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                          itemCount: upcoming.length,
                          itemBuilder: (context, index) => Padding(
                            padding: EdgeInsets.only(top: index == 0 ? 0 : 2),
                            child: _QueueRow(
                              track: upcoming[index],
                              number: index + 1,
                              onTap: () => controller.playUpcoming(index),
                            ),
                          ),
                        ),
                ),
                if (!controller.canEditQueue && upcoming.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: Text(
                      _queueEditHint(controller),
                      style: TextStyle(
                        color: AppColors.inkDim,
                        fontSize: 10.5,
                        height: 1.35,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _queueItem(BuildContext context, int index, Track track) {
    // Строку тащим целиком, без отдельной ручки: на компьютере — сразу,
    // на телефоне — после короткого удержания, чтобы обычная прокрутка
    // списка продолжала работать.
    final row = _QueueRow(
      track: track,
      number: index + 1,
      onTap: () => controller.playUpcoming(index),
    );
    // Свайп влево убирает трек, а вертикальное движение переставляет.
    return Dismissible(
      key: ValueKey("queue-${track.id}-$index"),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        decoration: BoxDecoration(
          color: const Color(0xFFD13B45),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delete_outline_rounded, size: 18, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              L10n.t("Убрать", "Remove"),
              style: TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      onDismissed: (_) => controller.removeUpcoming(index),
      child: _QueueDragStartListener(index: index, child: row),
    );
  }
}

// НАЧАЛО ПЕРЕТАСКИВАНИЯ СТРОКИ
// Мышь и стилус хватают строку сразу — на компьютере список всё равно
// прокручивается колесом. Пальцу нужно короткое удержание: иначе любой
// вертикальный жест перехватывал бы прокрутку очереди.
class _QueueDragStartListener extends StatelessWidget {
  const _QueueDragStartListener({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (event) {
        final list = SliverReorderableList.maybeOf(context);
        if (list == null) return;
        final recognizer = event.kind == PointerDeviceKind.touch
            ? DelayedMultiDragGestureRecognizer(
                debugOwner: this,
                delay: const Duration(milliseconds: 120),
              )
            : VerticalMultiDragGestureRecognizer(debugOwner: this);
        list.startItemDragReorder(
          index: index,
          event: event,
          recognizer: recognizer
            ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
        );
      },
      child: child,
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.track,
    this.number,
    this.label,
    this.current = false,
    this.onTap,
  });

  final Track track;
  final int? number;
  final String? label;
  final bool current;
  // Клик по строке запускает трек (для «Дальше» и «Ранее»). Текущий
  // трек остаётся без обработчика: он и так играет.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: current
            ? AppColors.purple.withValues(alpha: 0.1)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: current
            ? Border.all(color: AppColors.purple.withValues(alpha: 0.45))
            : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Center(
              child: current
                  ? Icon(
                      Icons.play_arrow_rounded,
                      size: 18,
                      color: AppColors.purple,
                    )
                  : Text(
                      label ?? "$number",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.inkDim,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 13,
                    fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                if (track.artist.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.inkDim, fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          if (track.duration != null) ...[
            const SizedBox(width: 8),
            Text(
              _formatQueueTime(track.duration!),
              style: TextStyle(color: AppColors.inkDim, fontSize: 11),
            ),
          ],
        ],
      ),
    );
    final onTap = this.onTap;
    if (onTap == null) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: row,
      ),
    );
  }
}

String _formatQueueTime(Duration duration) {
  String two(int value) => value.toString().padLeft(2, "0");
  return "${duration.inMinutes}:${two(duration.inSeconds.remainder(60))}";
}

String _queueModeLabel(PlaybackController controller) {
  final parts = <String>[];
  if (controller.shuffle) {
    parts.add(L10n.t("вперемешку", "shuffled"));
  }
  switch (controller.repeatMode) {
    case PlaybackRepeat.off:
      break;
    case PlaybackRepeat.all:
      parts.add(L10n.t("по кругу", "on repeat"));
    case PlaybackRepeat.one:
      parts.add(L10n.t("один трек", "one track"));
  }
  return parts.isEmpty
      ? L10n.t("Треки идут по порядку", "Playing in order")
      : L10n.t("Режим: ${parts.join(' • ')}", "Mode: ${parts.join(' • ')}");
}

String _queueEmptyLabel(PlaybackController controller) {
  if (controller.repeatMode == PlaybackRepeat.one) {
    return L10n.t(
      "После текущего трека он начнётся снова.",
      "The same track will start again after this one.",
    );
  }
  if (controller.shuffle) {
    return L10n.t(
      "Круг закончен — следующий трек выберется случайно.",
      "The cycle is complete — the next track will be chosen at random.",
    );
  }
  return L10n.t(
    "Это последний трек: дальше музыка остановится.",
    "This is the last track: playback will stop after it.",
  );
}

// Подсказка под списком, когда переставлять строки нельзя: в случайном
// режиме порядок строит история, а при повторе одного трека следующий
// всегда тот же. Объясняем это словами, а не просто запрещаем жест.
String _queueEditHint(PlaybackController controller) {
  if (controller.shuffle) {
    return L10n.t(
      "В случайном режиме порядок выбирается сам. Выключите перемешивание, чтобы двигать треки.",
      "In shuffle mode the order picks itself. Turn shuffle off to move tracks.",
    );
  }
  if (controller.repeatMode == PlaybackRepeat.one) {
    return L10n.t(
      "Включён повтор одного трека. Переключите повтор, чтобы менять очередь.",
      "One-track repeat is on. Change the repeat mode to edit the queue.",
    );
  }
  return L10n.t(
    "Текущий трек остаётся на месте, остальные можно переставлять.",
    "The current track stays in place; the rest can be reordered.",
  );
}
