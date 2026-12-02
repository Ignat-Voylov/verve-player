import 'package:flutter/material.dart';

import '../cover_palette.dart';

// Свечение вокруг обложки: дышит, пока играет трек. Цвета берутся из самой
// обложки (основной, второй и акцент), поэтому плеер не «фиолетовый всегда».
class CoverGlow extends StatefulWidget {
  const CoverGlow({
    super.key,
    required this.palette,
    required this.playing,
    this.size = 260,
  });

  final CoverPalette palette;
  final bool playing;
  final double size;

  @override
  State<CoverGlow> createState() => _CoverGlowState();
}

class _CoverGlowState extends State<CoverGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _pulse.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant CoverGlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.playing && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_pulse.value);
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              // Основной цвет — плотное свечение у самой обложки.
              BoxShadow(
                color: _color(palette.primary)
                    .withValues(alpha: 0.13 + 0.19 * t),
                blurRadius: 46 + 22 * t,
                spreadRadius: 2 + 7 * t,
              ),
              // Второй цвет — сдвинут влево-вверх, даёт цветной край.
              BoxShadow(
                color: _color(palette.secondary)
                    .withValues(alpha: 0.14 + 0.14 * t),
                blurRadius: 62 + 10 * t,
                spreadRadius: 2,
                offset: const Offset(-12, -9),
              ),
              // Акцент — сдвинут вправо-вниз, второй цветной край.
              BoxShadow(
                color: _color(palette.accent)
                    .withValues(alpha: 0.12 + 0.12 * t),
                blurRadius: 74 + 12 * t,
                spreadRadius: 4,
                offset: const Offset(12, 9),
              ),
            ],
          ),
        );
      },
    );
  }

  static Color _color(int rgb) => Color(0xFF000000 | rgb);
}
