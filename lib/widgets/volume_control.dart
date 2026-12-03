import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../app_theme.dart';
import 'skin_icon.dart';

// На телефоне наведения курсора нет: тап по динамику открывает карточку с
// ползунком, а долгое нажатие выключает/возвращает звук. На десктопе всё
// по-старому — навёл курсор, появился ползунок.
bool get volumeUsesTouch =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

// Зона нажатия по динамику: на десктопе компактная, на телефоне — под палец.
const double volumeDesktopHitSize = 28;
const double volumeTouchHitSize = 44;

// Карточка громкости на телефоне — вертикальная «капсула» справа от динамика,
// как в макете. Высота с запасом: ползунок должен читаться пальцем.
const double volumeTouchCardWidth = 44;
const double volumeTouchCardHeight = 184;
const double volumeTouchCardGap = 6;

// Компактная громкость: иконка динамика справа от кнопок, горизонтальный
// ползунок выезжает справа от неё при наведении. Клик по иконке —
// выключить/вернуть звук. Громкость своя, системную не трогаем.
class _VolumeCardData {
  const _VolumeCardData({required this.volume, required this.showPercent});

  final double volume;
  final bool showPercent;
}

class VolumeControl extends StatefulWidget {
  const VolumeControl({
    super.key,
    required this.volume,
    required this.onChanged,
  });

  final double volume;
  final ValueChanged<double> onChanged;

  @override
  State<VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<VolumeControl> {
  static const double _cardWidth = 170;
  static const double _cardHeight = 44;

  final LayerLink _link = LayerLink();
  final GlobalKey _iconKey = GlobalKey();
  final ValueNotifier<_VolumeCardData> _card = ValueNotifier(
    const _VolumeCardData(volume: 1, showPercent: false),
  );

  // Колесо мыши над динамиком: шаг на пиксель прокрутки.
  static const double _wheelStep = 0.0015;

  OverlayEntry? _entry;
  Timer? _closeTimer;
  Timer? _wheelTimer;
  bool _showWheelPercent = false;
  bool _open = false;
  bool _hoverCard = false;
  bool _hoverThumb = false;
  bool _dragging = false;
  double _value = 1;
  double _lastAudibleVolume = 1;
  double _offsetX = 12;
  double _offsetY = 0;
  // В узком окне карточка уходит под иконку, и процент тоже вниз.
  bool _labelBelow = false;
  // На телефоне капсула обычно справа от динамика. Если справа места нет,
  // отражаем её влево, чтобы не вылезать за край экрана.
  bool _flipLeft = false;
  bool get _showPercent => _dragging || _hoverThumb || _showWheelPercent;

  @override
  void initState() {
    super.initState();
    _value = widget.volume;
    if (_value > 0) _lastAudibleVolume = _value;
    // Карточка живёт отдельно от виджета: сразу кладём в неё настоящую
    // громкость, иначе первое наведение показывало бы 100 %.
    _card.value = _VolumeCardData(volume: _value, showPercent: false);
  }

  @override
  void didUpdateWidget(covariant VolumeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.volume == _value) {
      // Значение не менялось, но карточка могла остаться от прошлого
      // открытия плеера — выравниваем её на всякий случай.
      if (_card.value.volume != _value) _syncCard();
      return;
    }
    // Громкость поменяли не этим ползунком (например, стрелками ↑ ↓
    // или полосой в мини-плеере).
    _value = widget.volume;
    if (_value > 0) _lastAudibleVolume = _value;
    // Карточка живёт в отдельном оверлее, поэтому обновляем её после кадра:
    // перестраивать чужое дерево посреди сборки нельзя.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncCard();
      _showExternalChange();
    });
  }

  // Коротко показываем карточку и процент: так видно, что нажатие
  // сработало, даже если курсор сейчас не над динамиком.
  void _showExternalChange() {
    // На телефоне карточку открывает только тап по динамику: иначе она
    // всплывала бы сама при загрузке громкости из настроек.
    if (volumeUsesTouch) return;
    _showWheelPercent = true;
    _syncCard();
    if (!_open) _openCard();
    _wheelTimer?.cancel();
    _wheelTimer = Timer(const Duration(milliseconds: 900), () {
      _showWheelPercent = false;
      _syncCard();
      _closeCardSoon();
    });
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    _wheelTimer?.cancel();
    _entry?.remove();
    _entry = null;
    _card.dispose();
    super.dispose();
  }

  void _syncCard() {
    _card.value = _VolumeCardData(volume: _value, showPercent: _showPercent);
  }

  // Карточка открывается справа от иконки. Если справа места нет (узкое
  // окно) — показываем её под иконкой, прижав к краю экрана.
  void _updateOffset() {
    if (volumeUsesTouch) {
      _updateTouchOffset();
      return;
    }
    const gap = 12.0;
    final box = _iconKey.currentContext?.findRenderObject() as RenderBox?;
    var dx = gap;
    var dy = 0.0;
    _labelBelow = false;
    if (box != null && box.hasSize) {
      final screen = MediaQuery.sizeOf(context).width;
      final right = box.localToGlobal(Offset.zero).dx + box.size.width;
      final maxDx = screen - 16 - _cardWidth - right;
      if (maxDx < gap) {
        dx = maxDx;
        dy = 46;
        _labelBelow = true;
      }
    }
    _offsetX = dx;
    _offsetY = dy;
  }

  // Телефонная капсула: ставим её справа от динамика, а если там нет места —
  // слева. По вертикали держим внутри экрана, чтобы не залезть под системную
  // панель навигации.
  void _updateTouchOffset() {
    _flipLeft = false;
    _offsetX = volumeTouchCardGap;
    _offsetY = 0;
    final box = _iconKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final media = MediaQuery.of(context);
    final rect = box.localToGlobal(Offset.zero) & box.size;
    if (rect.right + volumeTouchCardGap + volumeTouchCardWidth >
        media.size.width - 8) {
      _flipLeft = true;
      _offsetX = -volumeTouchCardGap;
    }
    final safeTop = media.viewPadding.top + 12;
    final safeBottom = media.size.height - media.viewPadding.bottom - 12;
    final desiredTop = rect.center.dy - volumeTouchCardHeight / 2;
    final lastTop = safeBottom - volumeTouchCardHeight;
    final top = desiredTop.clamp(
      safeTop,
      lastTop < safeTop ? safeTop : lastTop,
    );
    _offsetY = top - desiredTop;
  }

  void _openCard() {
    _closeTimer?.cancel();
    if (_entry != null) return;
    // Перед показом всегда берём актуальную громкость: её могли поменять
    // в мини-плеере, стрелками или колесом, пока карточки не было.
    _syncCard();
    _updateOffset();
    _entry = OverlayEntry(builder: (_) => _buildCard());
    Overlay.of(context).insert(_entry!);
    setState(() => _open = true);
  }

  void _closeCardSoon([Duration delay = const Duration(milliseconds: 220)]) {
    _closeTimer?.cancel();
    _closeTimer = Timer(delay, () {
      if (_dragging || _hoverCard) return;
      _removeCard();
    });
  }

  void _removeCard() {
    _closeTimer?.cancel();
    _entry?.remove();
    _entry = null;
    if (mounted) {
      setState(() {
        _open = false;
        _hoverThumb = false;
      });
    }
  }

  void _setVolume(double value) {
    _value = value;
    widget.onChanged(value);
    _syncCard();
  }

  void _toggleMute() {
    if (_value > 0) {
      _lastAudibleVolume = _value;
      _setVolume(0);
    } else {
      _setVolume(_lastAudibleVolume <= 0 ? 0.7 : _lastAudibleVolume);
    }
  }

  // Телефон: тап по динамику открывает/закрывает карточку с ползунком —
  // иначе до громкости не добраться без наведения. Глушит долгое нажатие.
  void _toggleCard() {
    if (_open) {
      _removeCard();
    } else {
      _openCard();
    }
  }

  // Колесо мыши над динамиком: меняем громкость приложения (системную не
  // трогаем) и на пару секунд показываем процент.
  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final next = (_value - event.scrollDelta.dy * _wheelStep).clamp(0.0, 1.0);
    if (next == _value) return;
    _showWheelPercent = true;
    _wheelTimer?.cancel();
    _wheelTimer = Timer(const Duration(milliseconds: 900), () {
      _showWheelPercent = false;
      _syncCard();
    });
    _openCard();
    _setVolume(next);
  }

  IconData get _icon {
    if (widget.volume == 0) return Icons.volume_off;
    if (widget.volume < 0.5) return Icons.volume_down;
    return Icons.volume_up;
  }

  String get _iconFile {
    if (widget.volume == 0) return 'volume_off.png';
    if (widget.volume < 0.5) return 'volume_low.png';
    return 'volume_high.png';
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: MouseRegion(
        onEnter: (_) => _openCard(),
        onExit: (_) => _closeCardSoon(),
        cursor: SystemMouseCursors.click,
        child: Listener(
          onPointerSignal: _handlePointerSignal,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: volumeUsesTouch ? _toggleCard : _toggleMute,
            onLongPress: volumeUsesTouch ? _toggleMute : null,
            child: SizedBox(
              key: _iconKey,
              width: volumeUsesTouch
                  ? volumeTouchHitSize
                  : volumeDesktopHitSize,
              height: volumeUsesTouch
                  ? volumeTouchHitSize
                  : volumeDesktopHitSize,
              child: Center(
                child: SkinIcon(
                  file: _iconFile,
                  size: 22,
                  color: _open ? AppColors.ink : AppColors.inkDim,
                  fallback: _icon,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCard() =>
      volumeUsesTouch ? _buildTouchCard() : _buildDesktopCard();

  // Телефон: вертикальная капсула, прижатая к динамику справа (или слева,
  // если справа нет места). Процент живёт сверху капсулы и не прыгает.
  Widget _buildTouchCard() {
    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: _flipLeft ? Alignment.centerLeft : Alignment.centerRight,
        followerAnchor: _flipLeft
            ? Alignment.centerRight
            : Alignment.centerLeft,
        offset: Offset(_offsetX, _offsetY),
        child: SizedBox(
          width: volumeTouchCardWidth,
          height: volumeTouchCardHeight,
          child: ValueListenableBuilder<_VolumeCardData>(
            valueListenable: _card,
            builder: (context, data, _) {
              return Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(volumeTouchCardWidth / 2),
                  border: Border.all(color: AppColors.border),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: _VerticalVolumeSlider(
                        value: data.volume,
                        onChanged: _setVolume,
                        onChangeStart: () {
                          _dragging = true;
                          _syncCard();
                        },
                        onChangeEnd: () {
                          _dragging = false;
                          _syncCard();
                          // Даём посмотреть на результат, потом убираем.
                          _closeCardSoon(const Duration(milliseconds: 900));
                        },
                      ),
                    ),
                    Positioned(
                      top: 6,
                      left: 0,
                      right: 0,
                      child: Text(
                        '${(data.volume * 100).round()}%',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: data.volume > 0
                              ? AppColors.ink
                              : AppColors.inkDim,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  // Десктоп: прежняя горизонтальная карточка с процентом над бегунком.
  Widget _buildDesktopCard() {
    return Positioned(
      left: 0,
      top: 0,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.centerRight,
        followerAnchor: Alignment.centerLeft,
        offset: Offset(_offsetX, _offsetY),
        child: MouseRegion(
          onEnter: (_) {
            _hoverCard = true;
            _closeTimer?.cancel();
          },
          onExit: (_) {
            _hoverCard = false;
            _closeCardSoon();
          },
          child: SizedBox(
            width: _cardWidth,
            height: _cardHeight,
            child: ValueListenableBuilder<_VolumeCardData>(
              valueListenable: _card,
              builder: (context, data, _) {
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: AppColors.border),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 18,
                              offset: Offset(0, 6),
                            ),
                          ],
                        ),
                        child: VolumeSlider(
                          value: data.volume,
                          onChanged: _setVolume,
                          onChangeStart: () {
                            _dragging = true;
                            _syncCard();
                          },
                          onChangeEnd: () {
                            _dragging = false;
                            _syncCard();
                            _closeCardSoon();
                          },
                          onHoverX: _handleHoverX,
                        ),
                      ),
                    ),
                    // Процент висит над бегунком и едет вместе с ним.
                    Positioned(
                      bottom: _labelBelow ? null : _cardHeight + 6,
                      top: _labelBelow ? _cardHeight + 6 : null,
                      left: (25 + 120 * data.volume - 30).clamp(
                        -5.0,
                        _cardWidth - 55,
                      ),
                      width: 60,
                      child: AnimatedOpacity(
                        opacity: data.showPercent ? 1 : 0,
                        duration: const Duration(milliseconds: 120),
                        child: Text(
                          '${(data.volume * 100).round()}%',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            // В оверлее наследуется отладочный стиль Flutter
                            // (жёлтое двойное подчёркивание) — гасим его.
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  // Наведение на бегунок (а не на весь трек) показывает процент.
  void _handleHoverX(double? x) {
    const width = _cardWidth - 28;
    const inset = 11.0;
    final thumbX = inset + (width - inset * 2) * _value;
    final near = x != null && (x - thumbX).abs() <= 16;
    if (near != _hoverThumb) {
      _hoverThumb = near;
      _syncCard();
    }
  }
}

// Горизонтальный ползунок громкости: Material Slider не даёт нужного
// вида (тонкий трек, кастомный бегунок, показ процента), поэтому свой.
class VolumeSlider extends StatelessWidget {
  const VolumeSlider({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onChangeStart,
    required this.onChangeEnd,
    required this.onHoverX,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeStart;
  final VoidCallback onChangeEnd;
  final ValueChanged<double?> onHoverX;

  static const double _inset = 11;

  double _valueFromX(double x, double width) {
    final usable = width - _inset * 2;
    if (usable <= 0) return 0;
    return ((x - _inset) / usable).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            onChangeStart();
            onChanged(_valueFromX(details.localPosition.dx, width));
            onChangeEnd();
          },
          onHorizontalDragStart: (details) {
            onChangeStart();
            onChanged(_valueFromX(details.localPosition.dx, width));
          },
          onHorizontalDragUpdate: (details) {
            onChanged(_valueFromX(details.localPosition.dx, width));
          },
          onHorizontalDragEnd: (_) => onChangeEnd(),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onHover: (event) => onHoverX(event.localPosition.dx),
            onExit: (_) => onHoverX(null),
            child: CustomPaint(painter: _VolumeSliderPainter(value)),
          ),
        );
      },
    );
  }
}

class _VolumeSliderPainter extends CustomPainter {
  _VolumeSliderPainter(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = VolumeSlider._inset;
    final cy = size.height / 2;
    final left = inset;
    final right = size.width - inset;
    final track = Paint()
      ..color = AppColors.border
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(left, cy), Offset(right, cy), track);

    final thumbX = left + (right - left) * value;
    if (value > 0) {
      final fill = Paint()
        ..color = AppColors.purple
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(left, cy), Offset(thumbX, cy), fill);
    }

    canvas.drawCircle(
      Offset(thumbX, cy),
      11,
      Paint()..color = AppColors.purple.withValues(alpha: 0.25),
    );
    canvas.drawCircle(Offset(thumbX, cy), 6, Paint()..color = AppColors.ink);
  }

  @override
  bool shouldRepaint(_VolumeSliderPainter oldDelegate) =>
      oldDelegate.value != value;
}

// Вертикальный ползунок для телефона: снизу 0 %, сверху 100 %. Трек тонкий,
// бегунок крупный — по нему удобно попадать пальцем. Сверху оставлено место
// под процент, он рисуется в карточке.
class _VerticalVolumeSlider extends StatelessWidget {
  const _VerticalVolumeSlider({
    required this.value,
    required this.onChanged,
    required this.onChangeStart,
    required this.onChangeEnd,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeStart;
  final VoidCallback onChangeEnd;

  // Отступ сверху больше: там живёт подпись с процентом.
  static const double _topInset = 34;
  static const double _bottomInset = 20;

  double _valueFromY(double y, double height) {
    final usable = height - _topInset - _bottomInset;
    if (usable <= 0) return 0;
    return (1 - (y - _topInset) / usable).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) {
            onChangeStart();
            onChanged(_valueFromY(details.localPosition.dy, height));
            onChangeEnd();
          },
          onVerticalDragStart: (details) {
            onChangeStart();
            onChanged(_valueFromY(details.localPosition.dy, height));
          },
          onVerticalDragUpdate: (details) {
            onChanged(_valueFromY(details.localPosition.dy, height));
          },
          onVerticalDragEnd: (_) => onChangeEnd(),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: CustomPaint(painter: _VerticalVolumePainter(value)),
          ),
        );
      },
    );
  }
}

class _VerticalVolumePainter extends CustomPainter {
  _VerticalVolumePainter(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    const topInset = _VerticalVolumeSlider._topInset;
    const bottomInset = _VerticalVolumeSlider._bottomInset;
    final top = topInset;
    final bottom = size.height - bottomInset;
    final track = Paint()
      ..color = AppColors.border
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(x, top), Offset(x, bottom), track);

    final thumbY = top + (bottom - top) * (1 - value);
    if (value > 0) {
      final fill = Paint()
        ..color = AppColors.purple
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, thumbY), Offset(x, bottom), fill);
    }

    canvas.drawCircle(
      Offset(x, thumbY),
      11,
      Paint()..color = AppColors.purple.withValues(alpha: 0.25),
    );
    canvas.drawCircle(Offset(x, thumbY), 6, Paint()..color = AppColors.ink);
  }

  @override
  bool shouldRepaint(_VerticalVolumePainter oldDelegate) =>
      oldDelegate.value != value;
}
