import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../skins.dart';
import 'sprite_sheet.dart';

// ===== СПРАЙТОВЫЕ КНОПКИ =====
// Кадры лежат в спрайт-листах (assets/anim/*.png): одна строка, кадры
// одинаковой ширины. Нажатие проигрывает анимацию один раз.

class SpritePainter extends CustomPainter {
  const SpritePainter({
    required this.image,
    required this.frames,
    required this.frameIndex,
  });

  final ui.Image? image;
  final int frames;
  final int frameIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img == null) return;
    final frameWidth = img.width / frames;
    final src = Rect.fromLTWH(
      frameIndex.clamp(0, frames - 1) * frameWidth,
      0,
      frameWidth,
      img.height.toDouble(),
    );
    canvas.drawImageRect(
      img,
      src,
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(SpritePainter old) =>
      old.image != image ||
      old.frameIndex != frameIndex ||
      old.frames != frames;
}

// Отклик на нажатие: лёгкое уменьшение кнопки.
class PressScale extends StatefulWidget {
  const PressScale({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

// Кнопка с одноразовой анимацией (назад / вперёд).
class SpriteButton extends StatefulWidget {
  const SpriteButton({
    super.key,
    required this.sprite,
    required this.frames,
    required this.size,
    required this.onTap,
  });

  // Имя файла в папке скина ("previous.png" или "next.png").
  final String sprite;
  final int frames;
  final double size;
  final VoidCallback onTap;

  @override
  State<SpriteButton> createState() => _SpriteButtonState();
}

class _SpriteButtonState extends State<SpriteButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: spriteFrameDuration * widget.frames,
  );
  ui.Image? _image;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _controller.reset();
    });
    // Скин могли сменить или обновить: перечитываем спрайт на месте.
    SkinManager.instance.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    SkinManager.instance.removeListener(_reload);
    _controller.dispose();
    _image?.dispose();
    super.dispose();
  }

  void _reload() {
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final bytes = await SkinManager.instance.loadBytes(widget.sprite);
    if (!mounted || token != _loadToken || bytes == null) return;
    final image = await decodeSprite(bytes);
    if (!mounted || token != _loadToken) {
      image.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = image;
    });
  }

  void _handleTap() {
    widget.onTap();
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onTap: _handleTap,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: ClipOval(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final frame = (_controller.value * widget.frames).floor().clamp(
                0,
                widget.frames - 1,
              );
              return CustomPaint(
                painter: SpritePainter(
                  image: _image,
                  frames: widget.frames,
                  frameIndex: frame,
                ),
                size: Size.square(widget.size),
              );
            },
          ),
        ),
      ),
    );
  }
}

// Play / Pause. Две готовые последовательности по 13 кадров:
// to_paused — полоски → треугольник (нажали паузу),
// to_playing — треугольник → полоски (нажали play).
// Каждая играется вперёд, так что морф всегда идёт от текущей иконки к новой.
class PlayPauseButton extends StatefulWidget {
  const PlayPauseButton({
    super.key,
    required this.isPlaying,
    required this.size,
    required this.onTap,
  });

  final bool isPlaying;
  final double size;
  final VoidCallback onTap;

  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton>
    with SingleTickerProviderStateMixin {
  static const int frames = 13;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: spriteFrameDuration * frames,
    // 1.0 — «анимация закончена»: кнопка стоит на последнем кадре.
    value: 1,
  );

  ui.Image? _toPlaying;
  ui.Image? _toPaused;
  bool _isAnimating = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && _isAnimating) {
        setState(() => _isAnimating = false);
      }
    });
    SkinManager.instance.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    SkinManager.instance.removeListener(_reload);
    _controller.dispose();
    _toPlaying?.dispose();
    _toPaused?.dispose();
    super.dispose();
  }

  // Обе последовательности перечитываем вместе: скин меняется целиком.
  Future<void> _reload() async {
    final token = ++_loadToken;
    final playing = await SkinManager.instance.loadBytes('to_playing.png');
    final paused = await SkinManager.instance.loadBytes('to_paused.png');
    if (!mounted || token != _loadToken) return;
    final playingImage = playing == null ? null : await decodeSprite(playing);
    final pausedImage = paused == null ? null : await decodeSprite(paused);
    if (!mounted || token != _loadToken) {
      playingImage?.dispose();
      pausedImage?.dispose();
      return;
    }
    setState(() {
      _toPlaying?.dispose();
      _toPaused?.dispose();
      _toPlaying = playingImage;
      _toPaused = pausedImage;
    });
  }

  // Любое изменение состояния (тап, AirPods, медиа-клавиши) запускает морф.
  @override
  void didUpdateWidget(covariant PlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPlaying == widget.isPlaying) return;
    _isAnimating = true;
    // Если кнопку нажали посреди морфа, начинаем новую последовательность
    // с кадра, который совпадает с текущей картинкой: 1 - progress.
    final from = (1 - _controller.value).clamp(0.0, 1.0);
    _controller.forward(from: from);
  }

  @override
  Widget build(BuildContext context) {
    return PressScale(
      onTap: widget.onTap,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: ClipOval(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final frame = _isAnimating
                  ? (_controller.value * (frames - 1)).round()
                  : frames - 1;
              return CustomPaint(
                painter: SpritePainter(
                  image: widget.isPlaying ? _toPlaying : _toPaused,
                  frames: frames,
                  frameIndex: frame,
                ),
                size: Size.square(widget.size),
              );
            },
          ),
        ),
      ),
    );
  }
}
