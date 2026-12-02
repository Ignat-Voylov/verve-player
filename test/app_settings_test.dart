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
}
