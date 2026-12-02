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
    HotkeyAction.shuffle => L10n.t("Случайный трек", "Shuffle"),
    HotkeyAction.repeat => L10n.t("Повтор", "Repeat"),
    HotkeyAction.collapse => L10n.t("Свернуть плеер", "Collapse player"),
  };

  String get hint => switch (this) {
    HotkeyAction.playPause => L10n.t(
      "Работает и в меню, и в плеере",
      "Works in the menu and the player",
    ),
    HotkeyAction.seekBack => L10n.t(
      "На шаг перемотки из раздела «Остальное»",
      "By the seek step from the Other section",
    ),
    HotkeyAction.seekForward => L10n.t(
      "На шаг перемотки из раздела «Остальное»",
      "By the seek step from the Other section",
    ),
    HotkeyAction.volumeUp => L10n.t(
      "Шаг 5 %, системную громкость не трогает",
      "5 % steps, never touches system volume",
    ),
    HotkeyAction.volumeDown => L10n.t(
      "Шаг 5 %, системную громкость не трогает",
      "5 % steps, never touches system volume",
    ),
    HotkeyAction.shuffle => L10n.t(
      "Включает и выключает случайный порядок",
      "Turns random order on and off",
    ),
    HotkeyAction.repeat => L10n.t(
      "Выкл. → весь список → один трек",
      "Off → whole list → one track",
    ),
    HotkeyAction.collapse => L10n.t(
      "Сворачивает полноэкранный плеер в мини-плеер",
      "Collapses the full-screen player to the mini player",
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
