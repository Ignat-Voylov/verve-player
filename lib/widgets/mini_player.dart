import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../l10n.dart';
import '../playback_controller.dart';
import '../playback_order.dart';
import '../skins.dart';
import 'skin_icon.dart';
import 'sprite_button.dart';
import 'track_cover.dart';

// МИНИ-ПЛЕЕР
// Свёрнутый плеер внизу по центру: сверху полоса-перемотка, ниже фрагмент
// обложки, название, автор и маленькие иконки справа. Иконки авторские,
// без морф-анимации — только лёгкий отклик на нажатие.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({
    super.key,
    required this.controller,
    required this.onExpand,
    this.onExpandDrag,
    this.onExpandDragEnd,
    this.compact = false,
  });

  final PlaybackController controller;
  final VoidCallback onExpand;
  // Свайп вверх: progress 0 — мини-плеер, 1 — полный плеер.
  final ValueChanged<double>? onExpandDrag;
  final ValueChanged<bool>? onExpandDragEnd;

  // Компактный вид для низкого окна (телефон в альбомной ориентации):
  // без обложки, с меньшими отступами — карточка занимает вдвое меньше
  // высоты и не отнимает место у списка.
  final bool compact;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  bool _hover = false;

  // Свайп вверх по мини-плееру. Слушаем указатель напрямую, чтобы карточка
  // ехала за пальцем, а не ждала окончания жеста. Кнопки и ползунки внутри
  // продолжают получать свои нажатия.
  int? _dragPointer;
  Offset? _dragStart;
  Offset? _lastPoint;
  Duration? _lastTime;
  bool _dragging = false;
  double _dragDy = 0;
  double _velocity = 0;
  double _dragHeight = 1;

  void _pointerDown(PointerDownEvent event) {
    if (widget.onExpandDrag == null || _dragPointer != null) return;
    _dragPointer = event.pointer;
    _dragStart = event.position;
    _lastPoint = event.position;
    _lastTime = event.timeStamp;
    _dragDy = 0;
    _velocity = 0;
    _dragging = false;
    _dragHeight = (MediaQuery.sizeOf(
      context,
    ).height).clamp(1.0, double.infinity);
  }

  void _pointerMove(PointerMoveEvent event) {
    final start = _dragStart;
    if (event.pointer != _dragPointer || start == null) return;
    final dy = event.position.dy - start.dy;
    final dx = event.position.dx - start.dx;
    final last = _lastPoint;
    final lastTime = _lastTime;
    if (last != null && lastTime != null) {
      final micros = (event.timeStamp - lastTime).inMicroseconds;
      if (micros > 0) {
        _velocity = (event.position.dy - last.dy) / micros * 1000000;
      }
    }
    _lastPoint = event.position;
    _lastTime = event.timeStamp;
    if (!_dragging) {
      // Вверх и заметно вертикальнее, чем горизонтально.
      if (-dy < 12 || -dy < dx.abs()) return;
      _dragging = true;
    }
    _dragDy = dy > 0 ? 0 : -dy;
    widget.onExpandDrag!((_dragDy / _dragHeight).clamp(0.0, 1.0));
  }

  void _pointerUp(PointerUpEvent event) {
    if (event.pointer != _dragPointer) return;
    final started = _dragging;
    final open = started && (_dragDy > _dragHeight * 0.06 || _velocity < -350);
    _resetDrag();
    if (started) widget.onExpandDragEnd?.call(open);
  }

  void _pointerCancel(PointerCancelEvent event) {
    if (event.pointer != _dragPointer) return;
    final started = _dragging;
    _resetDrag();
    if (started) widget.onExpandDragEnd?.call(false);
  }

  void _resetDrag() {
    _dragPointer = null;
    _dragStart = null;
    _lastPoint = null;
    _lastTime = null;
    _dragging = false;
    _dragDy = 0;
    _velocity = 0;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final playback = widget.controller;
        final compact = widget.compact;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 20),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _pointerDown,
                  onPointerMove: _pointerMove,
                  onPointerUp: _pointerUp,
                  onPointerCancel: _pointerCancel,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onExpand,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      decoration: BoxDecoration(
                        color: AppColors.surface.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _hover
                              ? AppColors.purple.withValues(alpha: 0.55)
                              : AppColors.border,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Полоса длительности на самом верху карточки.
                          Padding(
                            padding: compact
                                ? const EdgeInsets.fromLTRB(12, 5, 12, 0)
                                : const EdgeInsets.fromLTRB(14, 9, 14, 0),
                            child: _MiniSeekBar(
                              progress: playback.progress,
                              onSeek: playback.seekTo,
                              onSeekEnd: playback.finishSeek,
                            ),
                          ),
                          Padding(
                            padding: compact
                                ? const EdgeInsets.fromLTRB(10, 2, 8, 6)
                                : const EdgeInsets.fromLTRB(12, 6, 10, 10),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                // На узкой карточке прячем обложку, чтобы
                                // название и полоса громкости остались.
                                final width = constraints.maxWidth;
                                final showCover = !compact;
                                final sliderWidth = compact
                                    ? 44.0
                                    : width >= 420
                                    ? 76.0
                                    : width >= 330
                                    ? 56.0
                                    : 44.0;
                                return Row(
                                  children: [
                                    if (showCover) ...[
                                      _cover(playback),
                                      const SizedBox(width: 12),
                                    ],
                                    Expanded(child: _titles(playback)),
                                    const SizedBox(width: 8),
                                    _MiniVolume(
                                      volume: playback.volume,
                                      width: sliderWidth,
                                      onChanged: playback.setVolume,
                                    ),
                                    const SizedBox(width: 4),
                                    _MiniToggleButton(
                                      icon: playback.repeatOne
                                          ? Icons.repeat_one_rounded
                                          : Icons.repeat_rounded,
                                      active: playback.repeatEnabled,
                                      tooltip: _repeatTooltip(playback),
                                      onTap: playback.cycleRepeat,
                                    ),
                                    _MiniToggleButton(
                                      icon: Icons.shuffle_rounded,
                                      active: playback.shuffle,
                                      tooltip: playback.shuffle
                                          ? L10n.t(
                                              "Случайный порядок включён",
                                              "Shuffle is on",
                                            )
                                          : L10n.t(
                                              "Случайный порядок выключен",
                                              "Shuffle is off",
                                            ),
                                      onTap: playback.toggleShuffle,
                                    ),
                                    const SizedBox(width: 4),
                                    _controls(playback),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // Фрагмент обложки текущего трека слева.
  Widget _cover(PlaybackController playback) => TrackCover(
    cover: playback.track.cover,
    artwork: playback.track.artwork,
    preferCover: playback.track.customCover,
    width: 46,
    height: 46,
    radius: 10,
    fallbackIconSize: 20,
  );

  Widget _titles(PlaybackController playback) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        playback.track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: AppColors.ink,
          fontSize: widget.compact ? 13.5 : 15,
          fontWeight: FontWeight.w700,
        ),
      ),
      SizedBox(height: widget.compact ? 1 : 2),
      Row(
        children: [
          if (playback.track.artist.isNotEmpty)
            Flexible(
              child: Text(
                playback.track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.inkDim,
                  fontSize: widget.compact ? 11 : 12,
                ),
              ),
            )
          else
            const Spacer(),
          const SizedBox(width: 8),
          // Точка остановки: сколько уже сыграно и сколько всего. Так видно
          // прогресс даже без наведения на полосу.
          Text(
            "${_miniTime(playback.position)} / ${_miniTime(playback.duration)}",
            style: TextStyle(
              color: AppColors.inkDim,
              fontSize: widget.compact ? 9.5 : 10.5,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    ],
  );

  // Подсказка зависит от текущего режима повтора: выкл. → список → один.
  String _repeatTooltip(PlaybackController playback) {
    return switch (playback.repeatMode) {
      PlaybackRepeat.off => L10n.t("Повтор выключен", "Repeat is off"),
      PlaybackRepeat.all => L10n.t("Повтор всего списка", "Repeat all"),
      PlaybackRepeat.one => L10n.t("Повтор одного трека", "Repeat one"),
    };
  }

  // Иконки справа. Стрелки в свёрнутом плеере — переключение треков,
  // как и в полном плеере. Кадры play/pause заполнены по всей высоте
  // (50/50), а стрелки занимают только 38/50 — поэтому у play/pause
  // высота меньше, иначе он выглядит заметно крупнее стрелок.
  Widget _controls(PlaybackController playback) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _MiniIconButton(
        file: 'previous_mini.png',
        height: widget.compact ? 20 : 24,
        tooltip: L10n.t("Предыдущий трек", "Previous track"),
        onTap: playback.playPrevious,
      ),
      const SizedBox(width: 6),
      _MiniIconButton(
        file: playback.isPlaying ? 'pause_mini.png' : 'play_mini.png',
        height: (widget.compact ? 20 : 24) * 38 / 50,
        tooltip: playback.isPlaying
            ? L10n.t("Пауза", "Pause")
            : L10n.t("Воспроизвести", "Play"),
        onTap: playback.togglePlay,
      ),
      const SizedBox(width: 6),
      _MiniIconButton(
        file: 'next_mini.png',
        height: widget.compact ? 20 : 24,
        tooltip: L10n.t("Следующий трек", "Next track"),
        onTap: playback.playNext,
      ),
    ],
  );
}

// Время в мини-плеере: минуты и секунды, без ведущего нуля у минут.
String _miniTime(Duration duration) {
  String two(int value) => value.toString().padLeft(2, "0");
  return "${duration.inMinutes}:${two(duration.inSeconds.remainder(60))}";
}

// ГРОМКОСТЬ В МИНИ-ПЛЕЕРЕ
// Иконка динамика посередине и всегда видимая тонкая полоса. Проценты
// показываются над полосой при наведении или перетаскивании. Это громкость
// приложения: системную мы не трогаем.
class _MiniVolume extends StatefulWidget {
  const _MiniVolume({
    required this.volume,
    required this.onChanged,
    required this.width,
  });

  final double volume;
  final ValueChanged<double> onChanged;

  // Ширина полосы; 0 — остаётся только иконка.
  final double width;

  @override
  State<_MiniVolume> createState() => _MiniVolumeState();
}

class _MiniVolumeState extends State<_MiniVolume> {
  bool _hover = false;
  double? _drag;
  double _lastVolume = 0.8;

  @override
  void initState() {
    super.initState();
    if (widget.volume > 0) _lastVolume = widget.volume;
  }

  @override
  void didUpdateWidget(covariant _MiniVolume oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.volume > 0) _lastVolume = widget.volume;
  }

  double get _value => (_drag ?? widget.volume).clamp(0.0, 1.0);

  void _toggleMute() {
    if (widget.volume > 0) {
      _lastVolume = widget.volume;
      widget.onChanged(0);
    } else {
      widget.onChanged(_lastVolume <= 0 ? 0.5 : _lastVolume);
    }
  }

  void _setFrom(double dx) {
    if (widget.width <= 0) return;
    final value = (dx / widget.width).clamp(0.0, 1.0);
    setState(() => _drag = value);
    widget.onChanged(value);
  }

  void _end() {
    if (_drag == null) return;
    setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    final icon = value == 0
        ? Icons.volume_off_rounded
        : value < 0.5
        ? Icons.volume_down_rounded
        : Icons.volume_up_rounded;
    final iconFile = value == 0
        ? 'volume_off.png'
        : value < 0.5
        ? 'volume_low.png'
        : 'volume_high.png';
    final showPercent = _hover || _drag != null;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Listener(
        // Колесо мыши над полосой тоже меняет громкость.
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent) return;
          final delta = event.scrollDelta.dy < 0 ? 0.05 : -0.05;
          widget.onChanged((widget.volume + delta).clamp(0.0, 1.0));
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message: L10n.t("Громкость приложения", "App volume"),
              waitDuration: const Duration(milliseconds: 600),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleMute,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 4,
                  ),
                  child: SkinIcon(
                    file: iconFile,
                    size: 18,
                    color: _hover ? AppColors.purpleLight : AppColors.inkDim,
                    fallback: icon,
                  ),
                ),
              ),
            ),
            if (widget.width > 0) ...[
              const SizedBox(width: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _setFrom(d.localPosition.dx),
                onTapUp: (_) => _end(),
                onTapCancel: _end,
                onHorizontalDragStart: (d) => _setFrom(d.localPosition.dx),
                onHorizontalDragUpdate: (d) => _setFrom(d.localPosition.dx),
                onHorizontalDragEnd: (_) => _end(),
                onHorizontalDragCancel: _end,
                child: SizedBox(
                  width: widget.width,
                  height: 26,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _MiniVolumePainter(value: value),
                        ),
                      ),
                      if (showPercent)
                        Positioned(
                          top: -18,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: Center(child: _percentPill(value)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Плашка с процентом: в тёмном скине тёмная, в светлом — белая с
  // фиолетовой рамкой, иначе она сливалась бы с карточкой мини-плеера.
  Widget _percentPill(double value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.isLight
          ? AppColors.surface
          : AppColors.background.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(
        color: AppColors.isLight
            ? AppColors.purple.withValues(alpha: 0.5)
            : AppColors.border,
      ),
      boxShadow: AppColors.isLight
          ? const [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 8,
                offset: Offset(0, 2),
              ),
            ]
          : null,
    ),
    child: Text(
      "${(value * 100).round()} %",
      style: TextStyle(
        color: AppColors.isLight ? AppColors.purpleDeep : AppColors.ink,
        fontSize: 9.5,
        fontWeight: FontWeight.w700,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class _MiniVolumePainter extends CustomPainter {
  const _MiniVolumePainter({required this.value});

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    const left = 2.0;
    final right = size.width - 2;
    if (right <= left) return;

    canvas.drawLine(
      Offset(left, cy),
      Offset(right, cy),
      Paint()
        ..color = AppColors.border
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    final value = this.value.clamp(0.0, 1.0);
    final x = left + (right - left) * value;
    if (value > 0) {
      canvas.drawLine(
        Offset(left, cy),
        Offset(x, cy),
        Paint()
          ..color = AppColors.purple
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.drawCircle(
      Offset(x, cy),
      4.5,
      Paint()..color = AppColors.purple.withValues(alpha: 0.25),
    );
    canvas.drawCircle(Offset(x, cy), 3, Paint()..color = AppColors.ink);
  }

  @override
  bool shouldRepaint(_MiniVolumePainter oldDelegate) =>
      oldDelegate.value != value;
}

// Маленький переключатель мини-плеера: повтор и случайный порядок.
// Включённый режим подсвечен фиолетовым, выключенный — приглушённый.
class _MiniToggleButton extends StatefulWidget {
  const _MiniToggleButton({
    required this.icon,
    required this.active,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_MiniToggleButton> createState() => _MiniToggleButtonState();
}

class _MiniToggleButtonState extends State<_MiniToggleButton> {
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
            duration: const Duration(milliseconds: 130),
            width: 26,
            height: 26,
            decoration: BoxDecoration(
              color: active
                  ? AppColors.purple.withValues(alpha: 0.18)
                  : _hover
                  ? AppColors.surface
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.icon,
              size: 16,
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

// Маленькая иконка: нажатие чуть уменьшает её, наведение подсвечивает.
class _MiniIconButton extends StatefulWidget {
  const _MiniIconButton({
    required this.file,
    required this.height,
    required this.tooltip,
    required this.onTap,
  });

  final String file;
  final double height;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_MiniIconButton> createState() => _MiniIconButtonState();
}

class _MiniIconButtonState extends State<_MiniIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    // Картинки 37×50, ширину берём по пропорции — она нужна для вёрстки.
    final width = widget.height * 37 / 50;
    final manager = SkinManager.instance;
    final provider = manager.provider(widget.file);
    // Белые иконки перекрашиваются в цвет текста: в светлом скине иначе
    // они пропадают на белой карточке. Цветной скин не трогаем.
    final tint = manager.tintIcons
        ? (AppColors.isLight ? AppColors.ink : Colors.white)
        : null;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: PressScale(
          onTap: widget.onTap,
          child: SizedBox(
            width: width + 8,
            height: widget.height + 8,
            child: Center(
              child: AnimatedOpacity(
                opacity: _hover ? 1 : 0.82,
                duration: const Duration(milliseconds: 120),
                child: provider == null
                    ? const SizedBox.shrink()
                    : Image(
                        image: provider,
                        width: width,
                        height: widget.height,
                        fit: BoxFit.contain,
                        color: tint,
                        colorBlendMode: tint == null ? null : BlendMode.srcIn,
                        filterQuality: FilterQuality.medium,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Тонкая полоса перемотки над мини-плеером: клик и перетаскивание.
class _MiniSeekBar extends StatefulWidget {
  const _MiniSeekBar({
    required this.progress,
    required this.onSeek,
    required this.onSeekEnd,
  });

  final double progress;
  final ValueChanged<double> onSeek;
  final ValueChanged<double> onSeekEnd;

  @override
  State<_MiniSeekBar> createState() => _MiniSeekBarState();
}

class _MiniSeekBarState extends State<_MiniSeekBar> {
  double? _drag;

  void _seek(double dx, double width) {
    if (width <= 0) return;
    final fraction = (dx / width).clamp(0.0, 1.0);
    setState(() => _drag = fraction);
    widget.onSeek(fraction);
  }

  void _end() {
    final fraction = _drag;
    if (fraction == null) return;
    widget.onSeekEnd(fraction);
    setState(() => _drag = null);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _seek(d.localPosition.dx, width),
            onTapUp: (_) => _end(),
            onTapCancel: _end,
            onHorizontalDragStart: (d) => _seek(d.localPosition.dx, width),
            onHorizontalDragUpdate: (d) => _seek(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) => _end(),
            onHorizontalDragCancel: _end,
            child: SizedBox(
              height: 14,
              child: CustomPaint(
                size: Size(width, 14),
                painter: _MiniSeekPainter(progress: _drag ?? widget.progress),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MiniSeekPainter extends CustomPainter {
  const _MiniSeekPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 6.0;
    final left = inset;
    final right = size.width - inset;
    if (right <= left) return;
    final cy = size.height / 2;
    final value = progress.clamp(0.0, 1.0);
    final x = left + (right - left) * value;

    canvas.drawLine(
      Offset(left, cy),
      Offset(right, cy),
      Paint()
        ..color = AppColors.border
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round,
    );
    if (value > 0) {
      canvas.drawLine(
        Offset(left, cy),
        Offset(x, cy),
        Paint()
          ..color = AppColors.purple
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round,
      );
    }
    // Точка бегунка: мягкое свечение + светлая середина.
    canvas.drawCircle(
      Offset(x, cy),
      6,
      Paint()..color = AppColors.purple.withValues(alpha: 0.28),
    );
    canvas.drawCircle(Offset(x, cy), 3.5, Paint()..color = AppColors.ink);
  }

  @override
  bool shouldRepaint(_MiniSeekPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
