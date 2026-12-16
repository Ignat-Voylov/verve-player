import 'package:flutter/material.dart';

import 'cover_palette.dart';

// СКИНЫ
// Палитра приложения: фиолетовый на почти чёрном (тёмный скин) или
// фиолетовый на светлом (белый скин). Все цвета собраны здесь, чтобы
// экраны не повторяли hex-коды. Текущий скин переключается в настройках,
// на вкладке «Skins».
enum AppSkin { dark, light }

class VervePalette {
  const VervePalette({
    required this.background,
    required this.ink,
    required this.inkDim,
    required this.surface,
    required this.border,
    required this.purple,
    required this.purpleDeep,
    required this.purpleLight,
    required this.danger,
    required this.dangerSurface,
    required this.dangerBorder,
    required this.dangerInk,
    required this.isLight,
  });

  final Color background;
  final Color ink; // основной текст
  final Color inkDim; // подписи, иконки
  final Color surface; // карточки, оверлеи
  final Color border; // рамки, пустые треки
  final Color purple;
  final Color purpleDeep;
  final Color purpleLight;
  final Color danger; // ошибки и удаление
  final Color dangerSurface; // плашка ошибки: фон
  final Color dangerBorder; // плашка ошибки: рамка
  final Color dangerInk; // плашка ошибки: текст
  final bool isLight;

  // Копия с заменой отдельных цветов: так пользовательский скин из
  // skin.json накладывает свои цвета поверх тёмной или светлой основы.
  VervePalette copyWith({
    Color? background,
    Color? ink,
    Color? inkDim,
    Color? surface,
    Color? border,
    Color? purple,
    Color? purpleDeep,
    Color? purpleLight,
    Color? danger,
    Color? dangerSurface,
    Color? dangerBorder,
    Color? dangerInk,
    bool? isLight,
  }) {
    return VervePalette(
      background: background ?? this.background,
      ink: ink ?? this.ink,
      inkDim: inkDim ?? this.inkDim,
      surface: surface ?? this.surface,
      border: border ?? this.border,
      purple: purple ?? this.purple,
      purpleDeep: purpleDeep ?? this.purpleDeep,
      purpleLight: purpleLight ?? this.purpleLight,
      danger: danger ?? this.danger,
      dangerSurface: dangerSurface ?? this.dangerSurface,
      dangerBorder: dangerBorder ?? this.dangerBorder,
      dangerInk: dangerInk ?? this.dangerInk,
      isLight: isLight ?? this.isLight,
    );
  }
}

const VervePalette _darkPalette = VervePalette(
  background: Color(0xFF151515),
  ink: Color(0xFFF5F0FF),
  inkDim: Color(0xFFB0A8C0),
  surface: Color(0xFF221C2A),
  border: Color(0xFF3A3145),
  purple: Color(0xFFA855F7),
  purpleDeep: Color(0xFF7C3AED),
  purpleLight: Color(0xFFD56BFF),
  danger: Color(0xFFFF8A8A),
  dangerSurface: Color(0xFF3A1F24),
  dangerBorder: Color(0xFF7A3540),
  dangerInk: Color(0xFFFFC9C9),
  isLight: false,
);

const VervePalette _lightPalette = VervePalette(
  background: Color(0xFFF0EAF9),
  ink: Color(0xFF1D1529),
  inkDim: Color(0xFF6B6180),
  surface: Color(0xFFFFFFFF),
  border: Color(0xFFDDD3ED),
  purple: Color(0xFF8B3FE8),
  purpleDeep: Color(0xFF6D28D9),
  purpleLight: Color(0xFF7C3AED),
  danger: Color(0xFFB3261E),
  dangerSurface: Color(0xFFFDECEA),
  dangerBorder: Color(0xFFF0BDB8),
  dangerInk: Color(0xFF8C1D18),
  isLight: true,
);

class AppColors {
  AppColors._();

  static VervePalette _current = _darkPalette;

  static VervePalette get palette => _current;
  static bool get isLight => _current.isLight;

  // Вызывается при смене скина и на старте приложения.
  static void use(AppSkin skin) {
    _current = skin == AppSkin.light ? _lightPalette : _darkPalette;
  }

  // Пользовательский скин приносит готовую палитру (основа + свои цвета).
  static void usePalette(VervePalette palette) {
    _current = palette;
  }

  static Color get background => _current.background;
  static Color get ink => _current.ink;
  static Color get inkDim => _current.inkDim;
  static Color get surface => _current.surface;
  static Color get border => _current.border;

  static Color get purple => _current.purple;
  static Color get purpleDeep => _current.purpleDeep;
  static Color get purpleLight => _current.purpleLight;
  static Color get danger => _current.danger;
  static Color get dangerSurface => _current.dangerSurface;
  static Color get dangerBorder => _current.dangerBorder;
  static Color get dangerInk => _current.dangerInk;

  // Запасная палитра обложки: у чёрно-белой картинки (например, у
  // встроенного логотипа Verve) своих оттенков нет. Раньше здесь был
  // жёстко зашит фиолетовый, поэтому фон оставался фиолетовым даже при
  // другом основном цвете. Теперь берём оттенки текущего акцента.
  static CoverPalette get accentCoverPalette => CoverPalette(
    purple.toARGB32() & 0xFFFFFF,
    purpleDeep.toARGB32() & 0xFFFFFF,
    purpleLight.toARGB32() & 0xFFFFFF,
  );
}

// Системная тема Material: ею рисуются диалоги, текстовые поля, снекбары и
// прочие стандартные виджеты. Цвета берём из текущего скина, чтобы светлая
// тема не оставляла тёмных прямоугольников.
ThemeData verveTheme() {
  final palette = AppColors.palette;
  final scheme = ColorScheme.fromSeed(
    seedColor: palette.purple,
    brightness: palette.isLight ? Brightness.light : Brightness.dark,
    surface: palette.surface,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.background,
    canvasColor: palette.surface,
    dividerColor: palette.border,
    dialogTheme: DialogThemeData(
      backgroundColor: palette.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    textTheme: ThemeData(brightness: scheme.brightness).textTheme
        .apply(bodyColor: palette.ink, displayColor: palette.ink),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.surface,
      contentTextStyle: TextStyle(color: palette.ink),
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      textStyle: TextStyle(color: palette.ink, fontSize: 12),
    ),
  );
}

// Текущая палитра скина — для превью в настройках.
VervePalette paletteOf(AppSkin skin) =>
    skin == AppSkin.light ? _lightPalette : _darkPalette;

Color _mix(Color a, Color b, double amount) =>
    Color.lerp(a, b, amount.clamp(0.0, 1.0)) ?? a;

// ПАЛИТРА ИЗ ДВУХ ЦВЕТОВ
// Пользователь выбирает основной (акцент) и второстепенный (фон) цвет —
// остальные оттенки выводим сами. Светлый фон автоматически переключает
// текст и подложки на тёмный вариант, поэтому контраст не теряется.
VervePalette paletteFromColors(Color primary, Color secondary) {
  final light = secondary.computeLuminance() > 0.45;
  final base = light ? _lightPalette : _darkPalette;
  final ink = light ? const Color(0xFF1D1529) : const Color(0xFFF5F0FF);
  final surface = light
      ? _mix(secondary, Colors.white, 0.65)
      : _mix(secondary, Colors.white, 0.07);
  final border = light
      ? _mix(secondary, ink, 0.16)
      : _mix(secondary, ink, 0.18);
  return base.copyWith(
    background: secondary,
    surface: surface,
    border: border,
    ink: ink,
    inkDim: _mix(ink, secondary, 0.42),
    purple: primary,
    purpleDeep: _mix(primary, Colors.black, 0.22),
    purpleLight: _mix(primary, Colors.white, 0.24),
    isLight: light,
  );
}

// Длительность одного кадра спрайтовых анимаций.
const Duration spriteFrameDuration = Duration(milliseconds: 40);
