import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../l10n.dart';
import '../window_controls.dart';

// СВОЯ РАМКА ОКНА
// На Windows системный заголовок отключён, поэтому сверху рисуем тонкую
// полосу: слева — область перетаскивания, справа — три кнопки. На других
// платформах AppFrame просто пропускает содержимое, и остаётся обычное окно.
class AppFrame extends StatelessWidget {
  const AppFrame({super.key, required this.child, this.scale = 1});

  final Widget child;

  // Множитель масштаба интерфейса: полоса заголовка должна расти и
  // уменьшаться вместе с остальным приложением, иначе при 50–150 %
  // системные кнопки выглядят чужими на фоне остального окна.
  final double scale;

  @override
  Widget build(BuildContext context) {
    if (!windowControlsSupported) return child;
    return ColoredBox(
      color: AppColors.background,
      child: Column(
        children: [
          AppTitleBar(scale: scale),
          Expanded(
            // Высота заголовка не должна попадать в MediaQuery: иначе
            // масштаб интерфейса считал бы окно выше, чем оно есть, и низ
            // экрана обрезался бы при увеличении.
            child: LayoutBuilder(
              builder: (context, constraints) {
                final media = MediaQuery.of(context);
                return MediaQuery(
                  data: media.copyWith(
                    size: Size(media.size.width, constraints.maxHeight),
                  ),
                  child: child,
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class AppTitleBar extends StatelessWidget {
  const AppTitleBar({super.key, this.scale = 1});

  final double scale;

  static const double baseHeight = 38;
  static const double _baseButtonWidth = 46;

  double get _scale => scale.clamp(0.5, 1.5);
  double get height => baseHeight * _scale;
  double get _buttonWidth => _baseButtonWidth * _scale;

  @override
  Widget build(BuildContext context) {
    final barHeight = height;
    return SizedBox(
      height: barHeight,
      child: Row(
        children: [
          // Пустая область слева — как в Spotify: за неё окно таскается,
          // двойной клик разворачивает и возвращает обратно.
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => startWindowDrag(),
              onDoubleTap: toggleMaximizeWindow,
              child: const MouseRegion(
                cursor: SystemMouseCursors.basic,
                child: SizedBox.expand(),
              ),
            ),
          ),
          _WindowButton(
            scale: _scale,
            width: _buttonWidth,
            tooltip: L10n.t("Свернуть", "Minimize"),
            onTap: minimizeWindow,
            icon: const _MinimizeIcon(),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: windowMaximized,
            builder: (context, maximized, _) => _WindowButton(
              scale: _scale,
              width: _buttonWidth,
              tooltip: maximized
                  ? L10n.t("Восстановить", "Restore")
                  : L10n.t("Развернуть", "Maximize"),
              onTap: toggleMaximizeWindow,
              icon: _MaximizeIcon(maximized: maximized),
            ),
          ),
          _WindowButton(
            scale: _scale,
            width: _buttonWidth,
            tooltip: L10n.t("Закрыть", "Close"),
            onTap: closeWindow,
            danger: true,
            icon: const _CloseIcon(),
          ),
          SizedBox(width: 2 * _scale),
        ],
      ),
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    required this.scale,
    required this.width,
    this.danger = false,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback onTap;
  final double scale;
  final double width;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  static const Color _closeHover = Color(0xFFE81123);
  static const Color _closePressed = Color(0xFFC50F1F);

  bool _hover = false;
  bool _pressed = false;

  Color get _background {
    if (!_hover) return Colors.transparent;
    if (widget.danger) return _pressed ? _closePressed : _closeHover;
    return AppColors.ink.withValues(alpha: _pressed ? 0.16 : 0.10);
  }

  Color get _foreground {
    if (widget.danger && _hover) return Colors.white;
    // Иконки держим полностью непрозрачными: полупрозрачный серый на
    // тёмной полосе читался как «выключенные».
    return AppColors.ink;
  }

  void _setHover(bool value) {
    if (_hover != value) setState(() => _hover = value);
    if (!value && _pressed) setState(() => _pressed = false);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => _setHover(true),
        onExit: (_) => _setHover(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            curve: Curves.easeOut,
            width: widget.width,
            height: AppTitleBar.baseHeight * widget.scale,
            color: _background,
            child: Center(
              child: Transform.scale(
                scale: widget.scale,
                child: IconTheme(
                  data: IconThemeData(color: _foreground, size: 14),
                  child: widget.icon,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Иконки рисуем сами: стандартные Material-иконки слишком толстые и
// «мультяшные» для системных кнопок окна.
class _MinimizeIcon extends StatelessWidget {
  const _MinimizeIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? AppColors.ink;
    return Container(width: 11, height: 1.2, color: color);
  }
}

class _MaximizeIcon extends StatelessWidget {
  const _MaximizeIcon({required this.maximized});

  final bool maximized;

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? AppColors.ink;
    return CustomPaint(
      size: const Size(12, 12),
      painter: _MaximizePainter(color: color, maximized: maximized),
    );
  }
}

class _MaximizePainter extends CustomPainter {
  _MaximizePainter({required this.color, required this.maximized});

  final Color color;
  final bool maximized;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    if (!maximized) {
      canvas.drawRect(const Rect.fromLTWH(1, 1, 10, 10), paint);
      return;
    }
    // Два наложенных квадрата — так выглядит кнопка «восстановить».
    canvas.drawRect(const Rect.fromLTWH(1, 4, 7, 7), paint);
    canvas.drawRect(const Rect.fromLTWH(4, 1, 7, 7), paint);
  }

  @override
  bool shouldRepaint(covariant _MaximizePainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.maximized != maximized;
  }
}

class _CloseIcon extends StatelessWidget {
  const _CloseIcon();

  @override
  Widget build(BuildContext context) {
    final color = IconTheme.of(context).color ?? AppColors.ink;
    return CustomPaint(
      size: const Size(11, 11),
      painter: _ClosePainter(color: color),
    );
  }
}

class _ClosePainter extends CustomPainter {
  _ClosePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(1, 1), const Offset(10, 10), paint);
    canvas.drawLine(const Offset(10, 1), const Offset(1, 10), paint);
  }

  @override
  bool shouldRepaint(covariant _ClosePainter oldDelegate) {
    return oldDelegate.color != color;
  }
}
