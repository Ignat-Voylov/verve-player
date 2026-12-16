import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verve/app_settings.dart';
import 'package:verve/app_theme.dart';
import 'package:verve/hotkeys.dart';
import 'package:verve/l10n.dart';

void main() {
  // Язык и скин — глобальные состояния: каждый тест начинает с русской
  // тёмной версии, иначе подписи зависели бы от порядка тестов.
  setUp(() {
    L10n.useEnglish(false);
    AppColors.use(AppSkin.dark);
  });
  test('шаг перемотки по умолчанию — 10 секунд', () {
    final settings = AppSettings();
    expect(settings.skipSeconds, 10);
    expect(settings.skipStep, const Duration(seconds: 10));
  });

  test('шаг перемотки не выходит за границы', () {
    final settings = AppSettings();
    settings.setSkipSeconds(1);
    expect(settings.skipSeconds, AppSettings.skipMin);
    settings.setSkipSeconds(1000);
    expect(settings.skipSeconds, AppSettings.skipMax);
    settings.setSkipSeconds(25);
    expect(settings.skipSeconds, 25);
  });

  test('пресет эквалайзера подписывает набор полос', () {
    final settings = AppSettings();
    expect(settings.eqPreset, "Плоский");
    settings.applyEqPreset("Бас");
    expect(settings.eqPreset, "Бас");
    expect(settings.eqBands.first, 7);
  });

  test('ручная полоса превращает пресет в «Свой»', () {
    final settings = AppSettings();
    settings.setEqBand(2, 5);
    expect(settings.eqPreset, "Свой");
    settings.setEqBand(2, 0);
    expect(settings.eqPreset, "Плоский");
  });

  test('язык переключается на английский и обратно', () {
    final settings = AppSettings();
    settings.setLanguage(AppLanguage.en);
    expect(settings.language, AppLanguage.en);
    expect(L10n.english, isTrue);
    settings.setLanguage(AppLanguage.ru);
    expect(settings.language, AppLanguage.ru);
    expect(L10n.english, isFalse);
  });

  test('скин меняет палитру и возвращается к тёмному', () {
    final settings = AppSettings();
    expect(settings.skin, AppSkin.dark);
    expect(AppColors.isLight, isFalse);
    settings.setSkin(AppSkin.light);
    expect(settings.skin, AppSkin.light);
    expect(AppColors.isLight, isTrue);
    settings.setSkin(AppSkin.dark);
    expect(AppColors.isLight, isFalse);
  });

  test('пустой Discord ID заменяется встроенным', () {
    final settings = AppSettings();
    expect(settings.discordClientId, AppSettings.defaultDiscordClientId);
    settings.setDiscordClientId('');
    expect(settings.discordClientId, AppSettings.defaultDiscordClientId);
    settings.setDiscordClientId('abc123');
    expect(settings.discordClientId, '123');
  });

  test('по умолчанию горячие клавиши стандартные', () {
    final settings = AppSettings();
    expect(settings.hotkeysAreDefault, isTrue);
    expect(
      settings.hotkeyFor(HotkeyAction.playPause),
      const HotkeyBinding(LogicalKeyboardKey.space),
    );
    expect(
      settings.hotkeyFor(HotkeyAction.volumeUp),
      const HotkeyBinding(LogicalKeyboardKey.arrowUp),
    );
    expect(
      settings.hotkeyFor(HotkeyAction.shuffle),
      const HotkeyBinding(LogicalKeyboardKey.keyR),
    );
    expect(
      settings.hotkeyFor(HotkeyAction.repeat),
      const HotkeyBinding(LogicalKeyboardKey.keyS),
    );
  });

  test('сворачивание закреплено за Esc и не переназначается', () {
    final settings = AppSettings();
    const escape = HotkeyBinding(LogicalKeyboardKey.escape);
    expect(settings.hotkeyFor(HotkeyAction.collapse), escape);
    expect(settings.actionFor(escape), HotkeyAction.collapse);
    expect(HotkeyAction.collapse.configurable, isFalse);
    // Строка в настройках только показывает Esc: другое сочетание не примут.
    expect(
      settings.setHotkey(
        HotkeyAction.collapse,
        const HotkeyBinding(LogicalKeyboardKey.keyE),
      ),
      isFalse,
    );
  });

  test('своё сочетание сохраняется и сбрасывается', () {
    final settings = AppSettings();
    const custom = HotkeyBinding(LogicalKeyboardKey.keyW, alt: true);
    expect(settings.setHotkey(HotkeyAction.volumeUp, custom), isTrue);
    expect(settings.hotkeyFor(HotkeyAction.volumeUp), custom);
    expect(settings.hotkeysAreDefault, isFalse);
    settings.resetHotkeys();
    expect(settings.hotkeysAreDefault, isTrue);
  });

  test('занятую комбинацию нельзя назначить дважды', () {
    final settings = AppSettings();
    final taken = settings.hotkeyFor(HotkeyAction.playPause)!;
    expect(settings.setHotkey(HotkeyAction.volumeUp, taken), isFalse);
    expect(
      settings.hotkeyFor(HotkeyAction.volumeUp),
      HotkeyAction.volumeUp.defaultBinding,
    );
    expect(settings.actionFor(taken), HotkeyAction.playPause);
  });

  test('подпись комбинации собирается из модификаторов', () {
    expect(
      const HotkeyBinding(LogicalKeyboardKey.keyW, alt: true).label,
      "Alt + W",
    );
    expect(
      const HotkeyBinding(LogicalKeyboardKey.keyR, ctrl: true, alt: true).label,
      "Ctrl + Alt + R",
    );
    expect(const HotkeyBinding(LogicalKeyboardKey.space).label, "Пробел");
    expect(const HotkeyBinding(LogicalKeyboardKey.escape).label, "Esc");
  });

  test('масштаб интерфейса шагает по 5 % и не выходит за границы', () {
    final settings = AppSettings();
    settings.setUiScale(1.12);
    expect(settings.uiScale, 1.1);
    settings.setUiScale(0.1);
    expect(settings.uiScale, AppSettings.scaleMin);
    settings.setUiScale(5);
    expect(settings.uiScale, AppSettings.scaleMax);
    settings.resetUiScale();
    expect(settings.uiScale, 1);
  });

  test('кроссфейд по умолчанию выключен и не выходит за границы', () {
    final settings = AppSettings();
    expect(settings.crossfadeSeconds, 0);
    settings.setCrossfadeSeconds(-3);
    expect(settings.crossfadeSeconds, AppSettings.crossfadeMin);
    settings.setCrossfadeSeconds(99);
    expect(settings.crossfadeSeconds, AppSettings.crossfadeMax);
    settings.setCrossfadeSeconds(6);
    expect(settings.crossfadeSeconds, 6);
  });

  test('свои цвета включаются выбором основного цвета', () {
    final settings = AppSettings();
    expect(settings.customColors, isFalse);
    expect(settings.customPrimary, AppSettings.defaultCustomPrimary);
    expect(settings.customSecondary, AppSettings.defaultCustomSecondary);

    const accent = Color(0xFF00AA88);
    settings.setCustomPrimary(accent);
    expect(settings.customColors, isTrue);
    expect(settings.customPrimary, accent);
    // Акцент палитры совпадает с выбранным цветом.
    expect(AppColors.purple, accent);
    // Подпись выбора в указателе разделов.
    expect(settings.skinLabel, "Свои цвета");
  });

  test('второстепенный цвет задаёт фон и переключает светлоту', () {
    final settings = AppSettings();
    const lightBackground = Color(0xFFF2F0F6);
    settings.setCustomSecondary(lightBackground);
    expect(settings.customColors, isTrue);
    expect(settings.customSecondary, lightBackground);
    expect(AppColors.background, lightBackground);
    expect(AppColors.isLight, isTrue);
  });

  test('встроенная тема выключает свои цвета', () {
    final settings = AppSettings();
    settings.setCustomPrimary(const Color(0xFF00AA88));
    expect(settings.customColors, isTrue);
    settings.setSkin(AppSkin.dark);
    expect(settings.customColors, isFalse);
    expect(settings.skin, AppSkin.dark);
    expect(AppColors.isLight, isFalse);
  });

  test('paletteFromColors выводит читаемые оттенки из двух цветов', () {
    final dark = paletteFromColors(
      const Color(0xFFA855F7),
      const Color(0xFF151515),
    );
    expect(dark.purple, const Color(0xFFA855F7));
    expect(dark.background, const Color(0xFF151515));
    expect(dark.isLight, isFalse);
    expect(dark.ink.computeLuminance(), greaterThan(0.5));

    final light = paletteFromColors(
      const Color(0xFF7A3BFF),
      const Color(0xFFF5F5F5),
    );
    expect(light.isLight, isTrue);
    expect(light.ink.computeLuminance(), lessThan(0.5));
  });
}
