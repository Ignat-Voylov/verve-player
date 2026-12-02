import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verve/app_theme.dart';
import 'package:verve/skins.dart';

// Разбор skin.json: цвета, основа палитры и название. Файлы и папки не
// трогаем — проверяем только чистые функции, чтобы тесты шли на всех ОС.

void main() {
  group('цвета skin.json', () {
    test('#RRGGBB и #AARRGGBB читаются как обычно', () {
      expect(parseSkinColor('#A855F7'), const Color(0xFFA855F7));
      expect(parseSkinColor('80A855F7'), const Color(0x80A855F7));
      expect(parseSkinColor('#80A855F7'), const Color(0x80A855F7));
    });

    test('короткий #RGB разворачивается в полный', () {
      expect(parseSkinColor('#abc'), const Color(0xFFAABBCC));
      expect(parseSkinColor('#f0f'), const Color(0xFFFF00FF));
    });

    test('пробелы вокруг значения не мешают', () {
      expect(parseSkinColor('  #7C3AED  '), const Color(0xFF7C3AED));
    });

    test('мусор и неверная длина дают null', () {
      expect(parseSkinColor(''), isNull);
      expect(parseSkinColor('#12'), isNull);
      expect(parseSkinColor('не цвет'), isNull);
      expect(parseSkinColor('#GGGGGG'), isNull);
      expect(parseSkinColor(42), isNull);
      expect(parseSkinColor(null), isNull);
    });
  });

  group('палитра скина', () {
    test('без colors остаётся тёмная основа', () {
      final palette = skinPaletteFromManifest({});
      expect(palette.background, paletteOf(AppSkin.dark).background);
      expect(palette.isLight, isFalse);
      expect(palette, isNot(paletteOf(AppSkin.light)));
    });

    test('base: light берёт светлую основу', () {
      final palette = skinPaletteFromManifest({'base': 'light'});
      expect(palette.background, paletteOf(AppSkin.light).background);
      expect(palette.isLight, isTrue);
    });

    test('base читается без учёта регистра и пробелов', () {
      final palette = skinPaletteFromManifest({'base': ' Light '});
      expect(palette.background, paletteOf(AppSkin.light).background);
    });

    test('colors заменяют только указанные ключи', () {
      final base = paletteOf(AppSkin.dark);
      final palette = skinPaletteFromManifest({
        'colors': {
          'purple': '#00FF00',
          'background': '#101010',
          'inkDim': '#123456',
        },
      });
      expect(palette.purple, const Color(0xFF00FF00));
      expect(palette.background, const Color(0xFF101010));
      expect(palette.inkDim, const Color(0xFF123456));
      // Остальные цвета остались от основы.
      expect(palette.ink, base.ink);
      expect(palette.surface, base.surface);
      expect(palette.danger, base.danger);
    });

    test('битый цвет не ломает остальные', () {
      final palette = skinPaletteFromManifest({
        'colors': {'purple': 'нет', 'ink': '#FFFFFF'},
      });
      expect(palette.purple, paletteOf(AppSkin.dark).purple);
      expect(palette.ink, const Color(0xFFFFFFFF));
    });

    test('light: false делает светлую основу тёмной по контрасту', () {
      final palette = skinPaletteFromManifest({
        'base': 'light',
        'light': false,
      });
      expect(palette.background, paletteOf(AppSkin.light).background);
      expect(palette.isLight, isFalse);
    });

    test('colors не карта игнорируется', () {
      final palette = skinPaletteFromManifest({'colors': 'purple'});
      expect(palette.purple, paletteOf(AppSkin.dark).purple);
    });
  });

  group('название скина', () {
    test('имя из манифеста важнее имени папки', () {
      expect(skinDisplayName({'name': 'Neon'}, 'my-skin'), 'Neon');
    });

    test('пустое имя и его отсутствие заменяются папкой', () {
      expect(skinDisplayName({'name': '   '}, 'my-skin'), 'my-skin');
      expect(skinDisplayName({}, 'my-skin'), 'my-skin');
      expect(skinDisplayName({'name': 5}, 'my-skin'), 'my-skin');
    });
  });
}
