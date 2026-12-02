import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_theme.dart';

// Живой фон: размытая и окрашенная копия обложки. Пока играет трек,
// фон медленно «дышит» и уплывает; на паузе замирает.
class LivingBackdrop extends StatefulWidget {
  const LivingBackdrop({super.key, required this.image, required this.playing});

  final ui.Image? image;
  final bool playing;

  @override
  State<LivingBackdrop> createState() => _LivingBackdropState();
}

class _LivingBackdropState extends State<LivingBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 26),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _drift.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant LivingBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_drift.isAnimating) {
      _drift.repeat(reverse: true);
    } else if (!widget.playing && _drift.isAnimating) {
      _drift.stop();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _drift,
        builder: (context, _) {
          return CustomPaint(
            painter: _BackdropPainter(
              widget.image,
              Curves.easeInOut.transform(_drift.value),
            ),
            size: Size.infinite,
          );
        },
      ),
    );
  }
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.image, this.t);

  final ui.Image? image;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img == null) return;
    final fit = size.width / img.width > size.height / img.height
        ? size.width / img.width
        : size.height / img.height;
    final scale = fit * (1.12 + 0.10 * t);
    final w = img.width * scale;
    final h = img.height * scale;
    final dx = (size.width - w) / 2 + 12 * (t * 2 - 1);
    final dy = (size.height - h) / 2 - size.height * 0.11 - 14 * (t * 2 - 1);
    final dst = Rect.fromLTWH(dx, dy, w, h);
    final src = Rect.fromLTWH(
      0,
      0,
      img.width.toDouble(),
      img.height.toDouble(),
    );
    final paint = Paint()..filterQuality = FilterQuality.low;
    // Рисуем дважды: обычную и зеркальную копию — свечение становится
    // симметричным и не «уезжает» в одну сторону.
    // На светлом скине картинку приглушаем и накрываем белой вуалью: так
    // фон остаётся светлым, а тёмный текст — читаемым.
    final primary = AppColors.isLight ? 0.34 : 0.72;
    final mirrored = AppColors.isLight ? 0.24 : 0.58;
    canvas.drawImageRect(
      img,
      src,
      dst,
      paint..color = const Color(0xFFFFFFFF).withValues(alpha: primary),
    );
    canvas.save();
    canvas.translate(size.width, 0);
    canvas.scale(-1, 1);
    canvas.drawImageRect(
      img,
      src,
      dst,
      paint..color = const Color(0xFFFFFFFF).withValues(alpha: mirrored),
    );
    canvas.restore();
    if (AppColors.isLight) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.78),
      );
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.image != image;
}
