import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'l10n.dart';

// ГОРЯЧИЕ КЛАВИШИ
// Комбинация — это модификаторы (Ctrl, Alt, Shift, Win) плюс одна обычная
// клавиша. Так можно назначить и «Alt + W», и «Ctrl + Alt + R».
// Действия общие для меню и плеера: обработчик живёт в MainMenuScreen.

// ДЕЙСТВИЯ, КОТОРЫЕ МОЖНО ПОВЕСИТЬ НА КЛАВИШИ
enum HotkeyAction {
  playPause,
  seekBack,
  seekForward,
  volumeUp,
  volumeDown,
  shuffle,
  repeat,
  collapse,
}

extension HotkeyActionInfo on HotkeyAction {
  String get title => switch (this) {
    HotkeyAction.playPause => L10n.t(
      "Пауза и воспроизведение",
      "Play and pause",
    ),
    HotkeyAction.seekBack => L10n.t("Перемотка назад", "Seek back"),
    HotkeyAction.seekForward => L10n.t("Перемотка вперёд", "Seek forward"),
    HotkeyAction.volumeUp => L10n.t(
      "Громкость приложения выше",
      "App volume up",
    ),
    HotkeyAction.volumeDown => L10n.t(
      "Громкость приложения ниже",
      "App volume down",
    ),
    HotkeyAction.shuffle => L10n.t("Случайный порядок", "Shuffle"),
    HotkeyAction.repeat => L10n.t("Повтор", "Repeat"),
    HotkeyAction.collapse => L10n.t("Свернуть плеер", "Collapse player"),
  };

  String get hint => switch (this) {
    HotkeyAction.playPause => L10n.t(
      "Ставит на паузу и снова включает — в меню и в плеере",
      "Pauses and resumes — in the menu and in the player",
    ),
    HotkeyAction.seekBack => L10n.t(
      "Отматывает назад на столько секунд, сколько выбрано в «Остальном»",
      "Rewinds by the number of seconds chosen in Other",
    ),
    HotkeyAction.seekForward => L10n.t(
      "Отматывает вперёд на столько секунд, сколько выбрано в «Остальном»",
      "Fast-forwards by the number of seconds chosen in Other",
    ),
    HotkeyAction.volumeUp => L10n.t(
      "Делает звук Verve громче на 5 % — громкость системы не меняется",
      "Makes Verve 5 % louder — system volume stays untouched",
    ),
    HotkeyAction.volumeDown => L10n.t(
      "Делает звук Verve тише на 5 % — громкость системы не меняется",
      "Makes Verve 5 % quieter — system volume stays untouched",
    ),
    HotkeyAction.shuffle => L10n.t(
      "Перемешивает треки: следующий выбирается случайно, без повторов в круге",
      "Shuffles tracks: the next one is random, with no repeats within a cycle",
    ),
    HotkeyAction.repeat => L10n.t(
      "Переключает повтор: выключен → весь список → один трек",
      "Switches repeat: off → whole list → one track",
    ),
    HotkeyAction.collapse => L10n.t(
      "Плавно опускает плеер вниз, в мини-плеер",
      "Slides the player down into the mini player",
    ),
  };

  IconData get icon => switch (this) {
    HotkeyAction.playPause => Icons.play_arrow_rounded,
    HotkeyAction.seekBack => Icons.fast_rewind_rounded,
    HotkeyAction.seekForward => Icons.fast_forward_rounded,
    HotkeyAction.volumeUp => Icons.volume_up_rounded,
    HotkeyAction.volumeDown => Icons.volume_down_rounded,
    HotkeyAction.shuffle => Icons.shuffle_rounded,
    HotkeyAction.repeat => Icons.repeat_rounded,
    HotkeyAction.collapse => Icons.keyboard_arrow_down_rounded,
  };

  // Действие можно переназначить. Сворачивание закреплено за Esc и живёт
  // ещё и на кнопке плеера: строка в настройках только показывает клавишу.
  bool get configurable => this != HotkeyAction.collapse;

  // Что стоит по умолчанию — к этому же состоянию возвращает «Сбросить».
  HotkeyBinding? get defaultBinding => switch (this) {
    HotkeyAction.playPause => const HotkeyBinding(LogicalKeyboardKey.space),
    HotkeyAction.seekBack => const HotkeyBinding(LogicalKeyboardKey.arrowLeft),
    HotkeyAction.seekForward => const HotkeyBinding(
      LogicalKeyboardKey.arrowRight,
    ),
    HotkeyAction.volumeUp => const HotkeyBinding(LogicalKeyboardKey.arrowUp),
    HotkeyAction.volumeDown => const HotkeyBinding(
      LogicalKeyboardKey.arrowDown,
    ),
    HotkeyAction.shuffle => const HotkeyBinding(LogicalKeyboardKey.keyR),
    HotkeyAction.repeat => const HotkeyBinding(LogicalKeyboardKey.keyS),
    HotkeyAction.collapse => const HotkeyBinding(LogicalKeyboardKey.escape),
  };
}

// ОДНА КОМБИНАЦИЯ
@immutable
class HotkeyBinding {
  const HotkeyBinding(
    this.key, {
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.meta = false,
  });

  final LogicalKeyboardKey key;
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool meta;

  bool get hasModifiers => ctrl || alt || shift || meta;

  // Части подписи по порядку: сначала модификаторы, потом клавиша.
  List<String> get parts => [
    if (ctrl) "Ctrl",
    if (alt) "Alt",
    if (shift) "Shift",
    if (meta) "Win",
    keyLabel(key),
  ];

  String get label => parts.join(" + ");

  // Подпись зажатых модификаторов — для окна записи («Ctrl + Alt + …»).
  static String modifiersLabel({
    bool ctrl = false,
    bool alt = false,
    bool shift = false,
    bool meta = false,
  }) {
    return [
      if (ctrl) "Ctrl",
      if (alt) "Alt",
      if (shift) "Shift",
      if (meta) "Win",
    ].join(" + ");
  }

  // Комбинация из нажатия. null — нажат только модификатор: его показываем
  // в окне записи, но назначить отдельно нельзя.
  static HotkeyBinding? fromEvent(KeyEvent event) {
    final key = event.logicalKey;
    if (isModifierKey(key)) return null;
    final keyboard = HardwareKeyboard.instance;
    return HotkeyBinding(
      key,
      ctrl: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      meta: keyboard.isMetaPressed,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HotkeyBinding &&
      other.key == key &&
      other.ctrl == ctrl &&
      other.alt == alt &&
      other.shift == shift &&
      other.meta == meta;

  @override
  int get hashCode => Object.hash(key, ctrl, alt, shift, meta);

  @override
  String toString() => "HotkeyBinding($label)";
}

// Служебные клавиши: их нельзя назначить основной клавишей.
final Set<LogicalKeyboardKey> _modifierKeys = {
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.capsLock,
};

bool isModifierKey(LogicalKeyboardKey key) => _modifierKeys.contains(key);

// Читаемые названия клавиш, у которых нет нормальной подписи.
// Карта не const: ключи LogicalKeyboardKey переопределяют == и hashCode.
final Map<LogicalKeyboardKey, String> _keyLabels = {
  LogicalKeyboardKey.space: L10n.t("Пробел", "Space"),
  LogicalKeyboardKey.escape: "Esc",
  LogicalKeyboardKey.arrowLeft: "←",
  LogicalKeyboardKey.arrowRight: "→",
  LogicalKeyboardKey.arrowUp: "↑",
  LogicalKeyboardKey.arrowDown: "↓",
  LogicalKeyboardKey.enter: "Enter",
  LogicalKeyboardKey.numpadEnter: "Enter",
  LogicalKeyboardKey.tab: "Tab",
  LogicalKeyboardKey.backspace: "Backspace",
  LogicalKeyboardKey.delete: "Delete",
  LogicalKeyboardKey.insert: "Insert",
  LogicalKeyboardKey.home: "Home",
  LogicalKeyboardKey.end: "End",
  LogicalKeyboardKey.pageUp: "Page Up",
  LogicalKeyboardKey.pageDown: "Page Down",
  LogicalKeyboardKey.minus: "-",
  LogicalKeyboardKey.equal: "=",
  LogicalKeyboardKey.comma: ",",
  LogicalKeyboardKey.period: ".",
  LogicalKeyboardKey.slash: "/",
  LogicalKeyboardKey.semicolon: ";",
  LogicalKeyboardKey.quoteSingle: "'",
  LogicalKeyboardKey.bracketLeft: "[",
  LogicalKeyboardKey.bracketRight: "]",
  LogicalKeyboardKey.backslash: "\\",
  LogicalKeyboardKey.backquote: "`",
};

String keyLabel(LogicalKeyboardKey key) {
  final special = _keyLabels[key];
  if (special != null) return special;
  final label = key.keyLabel;
  return label.isEmpty ? (key.debugName ?? "?") : label;
}
