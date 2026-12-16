import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'hotkeys.dart';
import 'l10n.dart';
import 'skins.dart';

// СОРТИРОВКА БИБЛИОТЕКИ
// Выбор общий для компьютера и телефона и сохраняется на диск: приложение
// открывается в том же порядке, в котором его оставили. По умолчанию —
// по дате добавления, новые треки сверху.
enum TrackSort { added, alphabet, duration }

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
  static const String _scaleKey = "uiScale";
  static const String _sortKey = "trackSort";
  static const String _crossfadeKey = "crossfadeSeconds";
  static const String _customColorsKey = "customColorsOn";
  static const String _customPrimaryKey = "customPrimary";
  static const String _customSecondaryKey = "customSecondary";
  static const String _backgroundGradientKey = "backgroundGradient";

  // Свои цвета: основной (акцент) и второстепенный (фон).
  static const Color defaultCustomPrimary = Color(0xFFA855F7);
  static const Color defaultCustomSecondary = Color(0xFF151515);

  static const int crossfadeMin = 0;
  static const int crossfadeMax = 12;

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

  // КРОССФЕЙД
  // Сколько секунд до конца текущего трека начинать плавный переход.
  // 0 — обычная смена сразу после окончания, как раньше.
  int _crossfadeSeconds = 0;
  int get crossfadeSeconds => _crossfadeSeconds;

  void setCrossfadeSeconds(int seconds) {
    final next = seconds.clamp(crossfadeMin, crossfadeMax);
    if (next == _crossfadeSeconds) return;
    _crossfadeSeconds = next;
    _persist();
    notifyListeners();
  }

  // СКИН
  // Тёмный — по умолчанию, белый включается на вкладке «Skins».
  AppSkin _skin = AppSkin.dark;
  AppSkin get skin => _skin;

  // Папка пользовательского скина (имя папки в Документы/Verve/Skins).
  String? _customSkin;
  String? get customSkin => _customSkin;

  // СВОИ ЦВЕТА
  // Отдельный режим: пользователь задаёт акцент и фон, палитра собирается
  // из них. Работает и на телефоне, где папок со скинами нет.
  bool _customColors = false;
  bool get customColors => _customColors;

  Color _customPrimary = defaultCustomPrimary;
  Color get customPrimary => _customPrimary;

  Color _customSecondary = defaultCustomSecondary;
  Color get customSecondary => _customSecondary;

  VervePalette get customPalette =>
      paletteFromColors(_customPrimary, _customSecondary);

  // Подпись текущего выбора для указателя разделов.
  String get skinLabel {
    if (_customColors) return L10n.t("Свои цвета", "Custom colors");
    if (_customSkin != null) {
      return SkinManager.instance.active?.name ?? _customSkin!;
    }
    return _skin == AppSkin.light
        ? L10n.t("Белый", "White")
        : L10n.t("Тёмный", "Dark");
  }

  // Приоритет палитры: свои цвета → папка скина → встроенная тема.
  void _applyPalette() {
    if (_customColors) {
      AppColors.usePalette(customPalette);
      return;
    }
    final active = SkinManager.instance.active;
    if (_customSkin != null && active != null) {
      AppColors.usePalette(active.palette);
    } else {
      AppColors.use(_skin);
    }
  }

  void setSkin(AppSkin skin) {
    final hadCustom = _customSkin != null || _customColors;
    if (skin == _skin && !hadCustom) return;
    _skin = skin;
    _customSkin = null;
    _customColors = false;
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
    _customColors = false;
    _skin = skin.isLight ? AppSkin.light : AppSkin.dark;
    AppColors.usePalette(skin.palette);
    _persist();
    notifyListeners();
  }

  // Включение режима своих цветов снимает выбор папки скина: две палитры
  // одновременно не применяются.
  void setCustomColors(bool enabled) {
    if (enabled == _customColors) return;
    _customColors = enabled;
    if (enabled) {
      _customSkin = null;
      SkinManager.instance.deactivate();
    }
    _applyPalette();
    _persist();
    notifyListeners();
  }

  void setCustomPrimary(Color color) {
    if (color == _customPrimary && _customColors) return;
    _customPrimary = color;
    _customColors = true;
    _customSkin = null;
    SkinManager.instance.deactivate();
    _applyPalette();
    _persist();
    notifyListeners();
  }

  void setCustomSecondary(Color color) {
    if (color == _customSecondary && _customColors) return;
    _customSecondary = color;
    _customColors = true;
    _customSkin = null;
    SkinManager.instance.deactivate();
    _applyPalette();
    _persist();
    notifyListeners();
  }

  void resetCustomColors() {
    _customPrimary = defaultCustomPrimary;
    _customSecondary = defaultCustomSecondary;
    _applyPalette();
    _persist();
    notifyListeners();
  }

  // ГРАДИЕНТНЫЙ ФОН
  // Мягкое свечение обложки позади меню и плеера. Раньше оно было всегда;
  // теперь его можно выключить и оставить ровный фон текущего скина.
  bool _backgroundGradient = true;
  bool get backgroundGradient => _backgroundGradient;

  void setBackgroundGradient(bool enabled) {
    if (enabled == _backgroundGradient) return;
    _backgroundGradient = enabled;
    _persist();
    notifyListeners();
  }

  // Перечитывает папки скинов и применяет свежие картинки/цвета.
  Future<void> reloadSkins() async {
    await SkinManager.instance.refresh();
    if (_customColors) {
      _applyPalette();
    } else if (SkinManager.instance.active != null && _customSkin != null) {
      _applyPalette();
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

  // Удаляет папку скина. Если она была активной, включается встроенная тема.
  Future<bool> deleteCustomSkin(CustomSkin skin) async {
    final wasActive = _customSkin == skin.folder;
    final removed = await SkinManager.instance.deleteSkin(skin);
    if (!removed) return false;
    if (wasActive) {
      _customSkin = null;
      if (!_customColors) AppColors.use(_skin);
      _persist();
      notifyListeners();
    }
    return true;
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

  // Читаем сохранённые язык, скин и масштаб. Вызывается один раз до runApp.
  // phone — окно телефона: для него стандартный масштаб 75 %.
  Future<void> load({bool phone = false}) async {
    _phone = phone;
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
      // Масштаб сохраняется отдельно. Если его ещё нет, телефон стартует
      // с 75 %, а остальные экраны — со 100 %.
      final savedScale = prefs.getDouble(_scaleKey);
      _uiScale = (savedScale ?? defaultUiScale)
          .clamp(scaleMin, scaleMax)
          .toDouble();
      final savedSort = prefs.getString(_sortKey);
      _trackSort = TrackSort.values.firstWhere(
        (mode) => mode.name == savedSort,
        orElse: () => TrackSort.added,
      );
      _crossfadeSeconds = (prefs.getInt(_crossfadeKey) ?? _crossfadeSeconds)
          .clamp(crossfadeMin, crossfadeMax)
          .toInt();
      _customColors = prefs.getBool(_customColorsKey) ?? false;
      _backgroundGradient = prefs.getBool(_backgroundGradientKey) ?? true;
      _customPrimary = Color(
        prefs.getInt(_customPrimaryKey) ?? defaultCustomPrimary.toARGB32(),
      );
      _customSecondary = Color(
        prefs.getInt(_customSecondaryKey) ?? defaultCustomSecondary.toARGB32(),
      );
      // Папки пользовательских скинов читаем до первого кадра: иначе
      // сохранённый скин применился бы с заметной задержкой.
      await SkinManager.instance.init();
      final saved = prefs.getString(_customSkinKey);
      // Если включены свои цвета, папка скина не активна: цвета важнее.
      if (!_customColors && saved != null) {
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
    if (_customColors) {
      _customSkin = null;
      SkinManager.instance.deactivate();
    } else if (_customSkin == null) {
      SkinManager.instance.deactivate();
    }
    _applyPalette();
    L10n.useEnglish(_language == AppLanguage.en);
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_skinKey, _skin.name);
      await prefs.setString(_languageKey, _language.code);
      await prefs.setBool(_discordOnKey, _discordEnabled);
      await prefs.setString(_discordIdKey, _discordClientId);
      await prefs.setDouble(_scaleKey, _uiScale);
      await prefs.setString(_sortKey, _trackSort.name);
      await prefs.setInt(_crossfadeKey, _crossfadeSeconds);
      await prefs.setBool(_customColorsKey, _customColors);
      await prefs.setBool(_backgroundGradientKey, _backgroundGradient);
      await prefs.setInt(_customPrimaryKey, _customPrimary.toARGB32());
      await prefs.setInt(_customSecondaryKey, _customSecondary.toARGB32());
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
  // На телефоне удобнее начинать с 75 %, на компьютере и планшете — со 100 %.
  static const double scaleMin = 0.5;
  static const double scaleMax = 1.5;
  static const double scaleStep = 0.05;

  // Телефон определяется до первого кадра по ширине окна. Планшет и
  // компьютер остаются на 100 %.
  bool _phone = false;
  bool get isPhone => _phone;
  double get defaultUiScale => _phone ? 0.75 : 1;

  double _uiScale = 1;
  double get uiScale => _uiScale;

  void setUiScale(double value) {
    final clamped = value.clamp(scaleMin, scaleMax);
    final stepped = (clamped / scaleStep).round() * scaleStep;
    // Округляем до сотых, иначе на экране появляется 109.999999 %.
    final next = double.parse(stepped.toStringAsFixed(2));
    if (next == _uiScale) return;
    _uiScale = next;
    _persist();
    notifyListeners();
  }

  void resetUiScale() => setUiScale(defaultUiScale);

  // СОРТИРОВКА БИБЛИОТЕКИ
  TrackSort _trackSort = TrackSort.added;
  TrackSort get trackSort => _trackSort;

  void setTrackSort(TrackSort sort) {
    if (sort == _trackSort) return;
    _trackSort = sort;
    _persist();
    notifyListeners();
  }

  String trackSortLabel(TrackSort sort) => switch (sort) {
    TrackSort.added => L10n.t("По дате добавления", "Date added"),
    TrackSort.alphabet => L10n.t("По алфавиту", "A–Z"),
    TrackSort.duration => L10n.t("По длительности", "Duration"),
  };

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
