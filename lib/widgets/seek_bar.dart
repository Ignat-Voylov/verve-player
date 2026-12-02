import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_theme.dart';

// Полоса перемотки на авторских картинках: пустая полоса + заполненная
// поверх неё (обрезается по прогрессу) + вертикальный бегунок thumb.png.
// Полоса низкая, бегунок выше её — так его видно на любой длине трека.
const double seekStripHeight = 20;
const double seekThumbHeight = 36;

class SeekBar extends StatefulWidget {
  const SeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.onSeekEnd,
    required this.emptyImage,
    required this.filledImage,
    required this.thumbImage,
  });

  final Duration position;
  final Duration duration;
  final ValueChanged<double> onSeek;
  final ValueChanged<double> onSeekEnd;
  final ui.Image? emptyImage;
  final ui.Image? filledImage;
  final ui.Image? thumbImage;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;

  double get _progress {
    final drag = _drag;
    if (drag != null) return drag;
    final total = widget.duration.inMilliseconds;
    if (total <= 0) return 0;
    return (widget.position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  void _seekTo(double fraction) {
    final value = fraction.clamp(0.0, 1.0);
    setState(() => _drag = value);
    // Отдаём каждое движение: родитель обновляет подпись сразу,
    // а само аудио перематывает с собственной задержкой.
    widget.onSeek(value);
  }

  void _endDrag() {
    final value = _drag;
    if (value != null) widget.onSeekEnd(value);
    if (_drag != null) setState(() => _drag = null);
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
            // Клик — сразу перемотка в точку; перетаскивание — плавно.
            onTapDown: (d) => _seekTo(d.localPosition.dx / width),
            onTapUp: (_) => _endDrag(),
            onTapCancel: _endDrag,
            onHorizontalDragStart: (d) => _seekTo(d.localPosition.dx / width),
            onHorizontalDragUpdate: (d) => _seekTo(d.localPosition.dx / width),
            onHorizontalDragEnd: (_) => _endDrag(),
            onHorizontalDragCancel: _endDrag,
            child: SizedBox(
              height: seekThumbHeight,
              child: CustomPaint(
                size: Size(width, seekThumbHeight),
                painter: SeekBarPainter(
                  empty: widget.emptyImage,
                  filled: widget.filledImage,
                  thumb: widget.thumbImage,
                  progress: _progress,
                  // Тема входит в painter: при переключении скина картинка
                  // должна перекраситься сразу, а не после перемотки.
                  light: AppColors.isLight,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class SeekBarPainter extends CustomPainter {
  const SeekBarPainter({
    required this.empty,
    required this.filled,
    required this.thumb,
    required this.progress,
    required this.light,
  });

  final ui.Image? empty;
  final ui.Image? filled;
  final ui.Image? thumb;
  final double progress;
  final bool light;

  static Rect _src(ui.Image image) =>
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());

  // В thumb.png видимая полоса занимает x 6..15 из 21: по краям прозрачные
  // поля. Берём только её, чтобы правый край бегунка совпадал с заливкой.
  static Rect _thumbSrc(ui.Image image) => Rect.fromLTWH(
    image.width * 6 / 21,
    0,
    image.width * 10 / 21,
    image.height.toDouble(),
  );

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..filterQuality = FilterQuality.medium;
    final stripTop = (size.height - seekStripHeight) / 2;
    final strip = Rect.fromLTWH(0, stripTop, size.width, seekStripHeight);
    final filledWidth = size.width * progress.clamp(0.0, 1.0);

    // На белом скине авторская тёмная полоса превратилась бы в чёрную
    // ленту, а белая заливка — в невидимую. Поэтому на светлой теме
    // перекрашиваем картинки: пустая часть — в цвет рамки, заполненная —
    // в фиолетовый. Форма и прозрачность картинки при этом сохраняются.
    final emptyPaint = light
        ? (Paint()
            ..filterQuality = FilterQuality.medium
            ..colorFilter = ColorFilter.mode(AppColors.border, BlendMode.srcIn))
        : paint;
    final filledPaint = light
        ? (Paint()
            ..filterQuality = FilterQuality.medium
            ..colorFilter = ColorFilter.mode(AppColors.purple, BlendMode.srcIn))
        : paint;

    // Пустая полоса.
    if (empty != null) {
      canvas.drawImageRect(empty!, _src(empty!), strip, emptyPaint);
    } else {
      // Заглушка, пока картинка не загрузилась.
      canvas.drawRect(
        Rect.fromLTWH(0, strip.bottom - 3, size.width, 2),
        Paint()..color = AppColors.border,
      );
    }

    // Заполненная полоса — та же картинка, обрезанная по прогрессу.
    if (filledWidth > 0) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, stripTop, filledWidth, seekStripHeight));
      if (filled != null) {
        canvas.drawImageRect(filled!, _src(filled!), strip, filledPaint);
      } else {
        canvas.drawRect(
          Rect.fromLTWH(0, strip.bottom - 3, filledWidth, 2),
          Paint()..color = AppColors.purpleLight,
        );
      }
      canvas.restore();
    }

    // Бегунок: правый край ровно на границе заливки, по центру по высоте.
    final image = thumb;
    if (image != null) {
      final src = _thumbSrc(image);
      final scale = seekThumbHeight / image.height;
      final thumbWidth = src.width * scale;
      final maxLeft = size.width - thumbWidth;
      final left = (filledWidth - thumbWidth).clamp(
        0.0,
        maxLeft > 0 ? maxLeft : 0.0,
      );
      // В тёмной теме бегунок белый; на светлой — тёмный, иначе он
      // растворяется на фоне.
      final thumbPaint = light
          ? (Paint()
              ..filterQuality = FilterQuality.medium
              ..colorFilter = ColorFilter.mode(AppColors.ink, BlendMode.srcIn))
          : paint;
      canvas.drawImageRect(
        image,
        src,
        Rect.fromLTWH(left, 0, thumbWidth, seekThumbHeight),
        thumbPaint,
      );
    } else {
      final maxLeft = size.width - 4;
      final left = (filledWidth - 4).clamp(0.0, maxLeft > 0 ? maxLeft : 0.0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, 0, 4, seekThumbHeight),
          const Radius.circular(2),
        ),
        Paint()..color = AppColors.ink,
      );
    }
  }

  @override
  bool shouldRepaint(SeekBarPainter oldDelegate) =>
      oldDelegate.empty != empty ||
      oldDelegate.filled != filled ||
      oldDelegate.thumb != thumb ||
      oldDelegate.progress != progress ||
      oldDelegate.light != light;
}
