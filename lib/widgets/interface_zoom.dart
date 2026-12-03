import 'dart:async';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../app_theme.dart';
import '../l10n.dart';

// МАСШТАБ ИНТЕРФЕЙСА
// Обёртка вокруг всего приложения: рисует его с множителем из настроек и
// слушает Alt + колесо мыши. Масштаб меняется вокруг левого верхнего угла,
// поэтому меню не «уезжает» за край.
class InterfaceZoom extends StatefulWidget {
  const InterfaceZoom({super.key, required this.settings, required this.child});

  final AppSettings settings;
  final Widget child;

  @override
  State<InterfaceZoom> createState() => _InterfaceZoomState();
}

class _InterfaceZoomState extends State<InterfaceZoom>
    with WidgetsBindingObserver {
  // Колесо мыши приходит мелкими шагами (тачпады) или крупными (мышь),
  // поэтому копим прокрутку и меняем масштаб целыми шагами.
  static const double _wheelThreshold = 100;

  double _accum = 0;
  bool _altHeld = false;
  bool _showBadge = false;
  Timer? _badgeTimer;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _badgeTimer?.cancel();
    super.dispose();
  }

  // Alt+Tab отправляет отпускание Alt уже другому окну. Без сброса
  // _altHeld остаётся true, AbsorbPointer навсегда съедает мышь — окно
  // выглядит замороженным, хотя анимации продолжают идти.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _resetAlt();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.state == ViewFocusState.unfocused) _resetAlt();
  }

  void _resetAlt() {
    _accum = 0;
    if (!_altHeld) return;
    _altHeld = false;
    if (mounted) setState(() {});
  }

  // Пока зажат Alt, колесо меняет масштаб, а не прокручивает список под
  // курсором. Состояние ведём только по самим клавишам Alt: HardwareKeyboard
  // после потери фокуса может остаться с «зажатым» Alt.
  bool _handleKey(KeyEvent event) {
    final isAlt =
        event.logicalKey == LogicalKeyboardKey.altLeft ||
        event.logicalKey == LogicalKeyboardKey.altRight;
    if (!isAlt) return false;
    final held = event is! KeyUpEvent;
    if (held != _altHeld && mounted) {
      setState(() => _altHeld = held);
    }
    return false;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // Проверяем собственный флаг, а не HardwareKeyboard: после Alt+Tab
    // глобальное состояние клавиатуры может остаться «Alt зажат».
    if (!_altHeld) {
      _accum = 0;
      return;
    }
    // Забираем сигнал у списка под курсором. Слой поверх контента получает
    // его первым, поэтому регистрация в resolver выигрывает у Scrollable.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted) return;
      _accum += event.scrollDelta.dy;
      if (_accum.abs() < _wheelThreshold) return;
      final steps = _accum ~/ _wheelThreshold;
      _accum -= steps * _wheelThreshold;
      // Колесо вверх (отрицательная дельта) приближает.
      widget.settings.setUiScale(
        widget.settings.uiScale - steps * AppSettings.scaleStep,
      );
      _flashBadge();
    });
  }

  void _flashBadge() {
    _badgeTimer?.cancel();
    if (!_showBadge) setState(() => _showBadge = true);
    _badgeTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _showBadge = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) {
        final scale = widget.settings.uiScale;
        final media = MediaQuery.of(context);

        final content = Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (_showBadge)
              Positioned(
                left: 0,
                right: 0,
                // Выше мини-плеера, чтобы плашка его не перекрывала.
                bottom: 132,
                child: _ZoomBadge(scale: scale),
              ),
            // Прозрачный слой для Alt + колеса. Он получает сигнал раньше
            // списков и забирает его себе, но не перехватывает клики:
            // залипший Alt больше не может «заморозить» окно.
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerSignal: _onPointerSignal,
              ),
            ),
          ],
        );

        if ((scale - 1).abs() < 0.001) return content;

        // Логический размер экрана уменьшаем в scale раз, а затем растягиваем
        // результат обратно — так вёрстка считает, будто окно стало меньше,
        // и всё содержимое увеличивается вместе с текстом.
        //
        // OverflowBox стоит СНАРУЖИ Transform: он снимает жёсткие ограничения
        // и позволяет содержимому быть больше окна при масштабе меньше 100 %.
        // Иначе область попадания обрезалась бы по размеру окна, и нижняя
        // панель (а также правый край) переставали бы нажиматься.
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            minHeight: 0,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: media.size.width / scale,
                height: media.size.height / scale,
                child: MediaQuery(
                  data: media.copyWith(size: media.size / scale),
                  child: content,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// Плашка с текущим масштабом: появляется на время прокрутки колесом.
class _ZoomBadge extends StatelessWidget {
  const _ZoomBadge({required this.scale});

  final double scale;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 16,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.zoom_in_rounded,
                  size: 16,
                  color: AppColors.purpleLight,
                ),
                const SizedBox(width: 8),
                Text(
                  L10n.t(
                    "Масштаб ${(scale * 100).round()} %",
                    "Zoom ${(scale * 100).round()} %",
                  ),
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    // Плашка живёт выше Material, поэтому наследует отладочный
                    // стиль Flutter с жёлтым подчёркиванием — гасим его.
                    decoration: TextDecoration.none,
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
