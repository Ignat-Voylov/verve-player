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
  });

  final PlaybackController controller;
  final VoidCallback onCollapse;

  // Свайп вниз: progress 0 — плеер открыт, 1 — полностью уехал вниз.
  final ValueChanged<double>? onCollapseDrag;
  final ValueChanged<bool>? onCollapseDragEnd;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  double _dragDistance = 0;

  String _formatTime(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    return "${duration.inMinutes}:${twoDigits(duration.inSeconds.remainder(60))}";
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.background,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final playback = widget.controller;
          final palette = playback.coverArt?.palette ?? CoverPalette.fallback;
          return LayoutBuilder(
            builder: (context, constraints) {
              // В минимальном окне 835×610 обычная раскладка не влезает по
              // высоте. Сжимаем обложку и отступы, но порядок кнопок и
              // полоса перемотки остаются на месте.
              final metrics = _PlayerMetrics.forHeight(constraints.maxHeight);
              return Stack(
                children: [
                  // Живой фон: размытая и окрашенная обложка, медленно «дышит».
                  Positioned.fill(
                    child: LivingBackdrop(
                      image: playback.coverArt?.image,
                      playing: playback.isPlaying,
                    ),
                  ),
                  SafeArea(
                    child: LayoutBuilder(
                      builder: (context, safe) {
                        // Прежняя центрированная раскладка: обложка и текст
                        // стоят по центру свободного места. Внизу — полоса,
                        // время и кнопки. На телефоне вертикальная полоска
                        // громкости живёт в оверлее рядом с динамиком.
                        final Widget centered = SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: safe.maxHeight,
                            ),
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: metrics.topPadding,
                              ),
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
                        // пальцем. Список не прокручивается, когда контент
                        // помещается, поэтому жест доходит до этого слоя.
                        final Widget body = widget.onCollapseDrag == null
                            ? centered
                            : GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onVerticalDragStart: (_) => _dragDistance = 0,
                                onVerticalDragUpdate: (details) {
                                  _dragDistance += details.delta.dy;
                                  if (_dragDistance < 0) _dragDistance = 0;
                                  final height = constraints.maxHeight;
                                  widget.onCollapseDrag!(
                                    height <= 0
                                        ? 0
                                        : (_dragDistance / height).clamp(
                                            0.0,
                                            1.0,
                                          ),
                                  );
                                },
                                onVerticalDragEnd: (details) {
                                  final close =
                                      _dragDistance >
                                          constraints.maxHeight * 0.18 ||
                                      (details.primaryVelocity ?? 0) > 700;
                                  _dragDistance = 0;
                                  widget.onCollapseDragEnd?.call(close);
                                },
                                onVerticalDragCancel: () {
                                  _dragDistance = 0;
                                  widget.onCollapseDragEnd?.call(false);
                                },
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
        message: L10n.t("Открыть обложку", "Open cover"),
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
                      ? L10n.t("Случайный порядок включён", "Shuffle is on")
                      : L10n.t("Случайный порядок выключен", "Shuffle is off"),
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
      PlaybackRepeat.off => L10n.t("Повтор выключен", "Repeat is off"),
      PlaybackRepeat.all => L10n.t("Повтор всего списка", "Repeat all"),
      PlaybackRepeat.one => L10n.t("Повтор одного трека", "Repeat one"),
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
