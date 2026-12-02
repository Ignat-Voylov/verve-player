import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'hotkeys.dart';
import 'l10n.dart';
import 'skins.dart';

// ЯЗЫК ИНТЕРФЕЙСА
// Переведены два языка: русский и английский. Код нужен для MaterialApp,
// чтобы системные подписи (кнопки, меню) совпадали с языком приложения.
enum AppLanguage {
  ru("Русский", "RU", "ru"),
  en("English", "EN", "en");

  const AppLanguage(this.title, this.badge, this.code);

  final String title;
  final String badge;
  final String code;
}

// НАСТРОЙКИ ПРИЛОЖЕНИЯ
// Всё, что пользователь меняет в разделе «Настройки» и что не является
// состоянием плеера. Живёт в одном объекте: значения переживают переход
// между вкладками и раскрытие плеера.
// Язык и скин сохраняются на диск: после перезапуска приложение выглядит
// так же, как его оставили.
class AppSettings extends ChangeNotifier {
  static const String _languageKey = "language";
  static const String _skinKey = "skin";
  static const String _customSkinKey = "customSkin";
  static const String _discordOnKey = "discordOn";
  static const String _discordIdKey = "discordId";

  // ШАГ ПЕРЕМОТКИ
  // Им пользуются стрелки ← → в полноэкранном плеере.
  static const int skipMin = 5;
  static const int skipMax = 120;
  static const int skipIncrement = 5;

  int _skipSeconds = 10;
  int get skipSeconds => _skipSeconds;
  Duration get skipStep => Duration(seconds: _skipSeconds);

  void setSkipSeconds(int seconds) {
    final next = seconds.clamp(skipMin, skipMax);
    if (next == _skipSeconds) return;
    _skipSeconds = next;
    notifyListeners();
  }

  // СКИН
  // Тёмный — по умолчанию, белый включается на вкладке «Skins».
  AppSkin _skin = AppSkin.dark;
  AppSkin get skin => _skin;

  // Папка пользовательского скина (имя папки в Документы/Verve/Skins).
  String? _customSkin;
  String? get customSkin => _customSkin;

  // Подпись текущего выбора для указателя разделов.
  String get skinLabel {
    if (_customSkin != null) {
      return SkinManager.instance.active?.name ?? _customSkin!;
    }
    return _skin == AppSkin.light
        ? L10n.t("Белый", "White")
        : L10n.t("Тёмный", "Dark");
  }

  void setSkin(AppSkin skin) {
    final hadCustom = _customSkin != null;
    if (skin == _skin && !hadCustom) return;
    _skin = skin;
    _customSkin = null;
    SkinManager.instance.deactivate();
    // Палитра — глобальная, поэтому применяем её сразу: все экраны читают
    // цвета через AppColors и перерисуются после notifyListeners.
    AppColors.use(skin);
    _persist();
    notifyListeners();
  }

  Future<void> setCustomSkin(CustomSkin skin) async {
    final applied = await SkinManager.instance.activate(skin);
    if (!applied) return;
    _customSkin = skin.folder;
    _skin = skin.isLight ? AppSkin.light : AppSkin.dark;
    AppColors.usePalette(skin.palette);
    _persist();
    notifyListeners();
  }

  // Перечитывает папки скинов и применяет свежие картинки/цвета.
  Future<void> reloadSkins() async {
    await SkinManager.instance.refresh();
    final active = SkinManager.instance.active;
    if (active != null) {
      AppColors.usePalette(active.palette);
    } else if (_customSkin != null) {
      // Папку удалили — возвращаемся к встроенному скину.
      _customSkin = null;
      AppColors.use(_skin);
      _persist();
    }
    notifyListeners();
  }

  // Создаёт папку-шаблон и сразу применяет её.
  Future<CustomSkin?> createCustomSkin(String name) async {
    final created = await SkinManager.instance.createSkin(name);
    if (created == null) return null;
    await setCustomSkin(created);
    return created;
  }

  // ЯЗЫК
  AppLanguage _language = AppLanguage.ru;
  AppLanguage get language => _language;

  void setLanguage(AppLanguage language) {
    if (language == _language) return;
    _language = language;
    L10n.useEnglish(language == AppLanguage.en);
    _persist();
    notifyListeners();
  }

  // DISCORD RICH PRESENCE
  // Application ID приложения Verve player. Пользователь может заменить
  // его в настройках; активность включается и выключается переключателем,
  // а пустое поле означает «использовать встроенный ID».
  static const String defaultDiscordClientId = '1575129389077631117';

  bool _discordEnabled = false;
  bool get discordEnabled => _discordEnabled;

  String _discordClientId = defaultDiscordClientId;
  String get discordClientId => _discordClientId;

  void setDiscordEnabled(bool enabled) {
    if (enabled == _discordEnabled) return;
    _discordEnabled = enabled;
    _persist();
    notifyListeners();
  }

  void setDiscordClientId(String id) {
    // ID Discord состоит только из цифр; всё лишнее отбрасываем на месте.
    final digits = id.replaceAll(RegExp(r'[^0-9]'), '');
    // Пустое поле возвращает встроенный ID, а не отключает активность:
    // для выключения есть отдельный переключатель.
    final clipped = digits.length > 25 ? digits.substring(0, 25) : digits;
    final next = clipped.isEmpty ? defaultDiscordClientId : clipped;
    if (next == _discordClientId) return;
    _discordClientId = next;
    _persist();
    notifyListeners();
  }

  // Читаем сохранённые язык и скин. Вызывается один раз до runApp.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_skinKey) == AppSkin.light.name) {
        _skin = AppSkin.light;
      }
      if (prefs.getString(_languageKey) == AppLanguage.en.code) {
        _language = AppLanguage.en;
      }
      _discordEnabled = prefs.getBool(_discordOnKey) ?? false;
      // Пустой сохранённый ID означает «использовать встроенный»: старые
      // версии могли записать пустую строку до появления ID по умолчанию.
      final savedId = prefs.getString(_discordIdKey)?.trim() ?? '';
      _discordClientId = savedId.isEmpty ? defaultDiscordClientId : savedId;
      // Папки пользовательских скинов читаем до первого кадра: иначе
      // сохранённый скин применился бы с заметной задержкой.
      await SkinManager.instance.init();
      final saved = prefs.getString(_customSkinKey);
      if (saved != null) {
        for (final skin in SkinManager.instance.skins) {
          if (skin.folder == saved) {
            if (await SkinManager.instance.activate(skin)) {
              _customSkin = skin.folder;
              break;
            }
          }
        }
      }
    } catch (_) {
      // Хранилище недоступно (например, в тестах) — остаются значения
      // по умолчанию: тёмный скин и русский язык.
    }
    final custom = SkinManager.instance.active;
    if (_customSkin != null && custom != null) {
      AppColors.usePalette(custom.palette);
    } else {
      _customSkin = null;
      AppColors.use(_skin);
    }
    L10n.useEnglish(_language == AppLanguage.en);
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_skinKey, _skin.name);
      await prefs.setString(_languageKey, _language.code);
      await prefs.setBool(_discordOnKey, _discordEnabled);
      await prefs.setString(_discordIdKey, _discordClientId);
      final custom = _customSkin;
      if (custom == null) {
        await prefs.remove(_customSkinKey);
      } else {
        await prefs.setString(_customSkinKey, custom);
      }
    } catch (_) {
      // Не смогли сохранить — настройки продолжат работать до перезапуска.
    }
  }

  // ЭКВАЛАЙЗЕР
  // Пять полос в децибелах, от низких частот к высоким. Пока это только
  // сохранённые значения: обработка звука появится вместе с аудиодвижком.
  static const List<String> eqLabels = ["60", "250", "1k", "4k", "12k"];
  static const double eqMin = -12;
  static const double eqMax = 12;

  // Ключи пресетов не переводятся: по ним ищется текущий набор полос.
  // На экран выводится eqPresetLabel.
  static const Map<String, List<double>> eqPresets = {
    "Плоский": [0, 0, 0, 0, 0],
    "Тёплый": [4, 2, 0, -1, -2],
    "Вокал": [-2, -1, 3, 4, 1],
    "Бас": [7, 4, 0, -1, -2],
  };

  static const String _customPreset = "Свой";

  String eqPresetLabel(String name) {
    switch (name) {
      case "Плоский":
        return L10n.t("Плоский", "Flat");
      case "Тёплый":
        return L10n.t("Тёплый", "Warm");
      case "Вокал":
        return L10n.t("Вокал", "Vocal");
      case "Бас":
        return L10n.t("Бас", "Bass");
      default:
        return L10n.t("Свой", "Custom");
    }
  }

  List<double> _eqBands = List.of(eqPresets["Плоский"]!);
  List<double> get eqBands => List.unmodifiable(_eqBands);

  // Подпись текущего набора полос: имя пресета или «Свой».
  String get eqPreset {
    for (final entry in eqPresets.entries) {
      if (listEquals(entry.value, _eqBands)) return entry.key;
    }
    return _customPreset;
  }

  void setEqBand(int index, double db) {
    if (index < 0 || index >= _eqBands.length) return;
    final next = db.clamp(eqMin, eqMax);
    if (next == _eqBands[index]) return;
    _eqBands = List.of(_eqBands)..[index] = next;
    notifyListeners();
  }

  void applyEqPreset(String name) {
    final preset = eqPresets[name];
    if (preset == null) return;
    _eqBands = List.of(preset);
    notifyListeners();
  }

  // МАСШТАБ ИНТЕРФЕЙСА
  // Всё приложение рисуется с этим множителем: и меню, и плеер, и настройки.
  // Alt + колесо мыши меняет его из любого места (см. InterfaceZoom).
  static const double scaleMin = 0.75;
  static const double scaleMax = 1.5;
  static const double scaleStep = 0.05;

  double _uiScale = 1;
  double get uiScale => _uiScale;

  void setUiScale(double value) {
    final clamped = value.clamp(scaleMin, scaleMax);
    final stepped = (clamped / scaleStep).round() * scaleStep;
    // Округляем до сотых, иначе на экране появляется 109.999999 %.
    final next = double.parse(stepped.toStringAsFixed(2));
    if (next == _uiScale) return;
    _uiScale = next;
    notifyListeners();
  }

  void resetUiScale() => setUiScale(1);

  // ГОРЯЧИЕ КЛАВИШИ
  // Одна комбинация на действие. Занятую комбинацию повторно не отдаём:
  // иначе одно нажатие запускало бы два действия.
  // Esc закреплён за сворачиванием: переназначить его нельзя, но клавиша
  // работает и проходит через actionFor, как обычная комбинация.
  final Map<HotkeyAction, HotkeyBinding?> _hotkeys = {
    for (final action in HotkeyAction.values) action: action.defaultBinding,
  };

  HotkeyBinding? hotkeyFor(HotkeyAction action) => _hotkeys[action];

  // Какое действие уже заняло эту комбинацию; null — свободна.
  HotkeyAction? actionFor(HotkeyBinding binding) {
    for (final entry in _hotkeys.entries) {
      if (entry.value != null && entry.value == binding) return entry.key;
    }
    return null;
  }

  // false — комбинация занята другим действием или действие нельзя менять.
  bool setHotkey(HotkeyAction action, HotkeyBinding binding) {
    if (!action.configurable) return false;
    final owner = actionFor(binding);
    if (owner != null && owner != action) return false;
    if (_hotkeys[action] == binding) return true;
    _hotkeys[action] = binding;
    notifyListeners();
    return true;
  }

  bool get hotkeysAreDefault => HotkeyAction.values.every(
    (action) => _hotkeys[action] == action.defaultBinding,
  );

  // Пока открыто окно записи комбинации, общий обработчик клавиш молчит:
  // иначе нажатие сразу выполняло бы действие — например, ↑ меняла бы
  // громкость, пока мы всего лишь назначаем новую клавишу.
  bool hotkeyRecording = false;

  void resetHotkeys() {
    var changed = false;
    for (final action in HotkeyAction.values) {
      if (_hotkeys[action] != action.defaultBinding) {
        _hotkeys[action] = action.defaultBinding;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }
}
