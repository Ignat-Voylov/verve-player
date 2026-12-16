import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../app_theme.dart';
import '../android_bridge.dart';
import '../discord/discord_presence.dart';
import '../hotkeys.dart';
import '../l10n.dart';
import '../library_dialogs.dart';
import '../music_library.dart';
import '../playback_controller.dart';
import '../skins.dart';

// НАСТРОЙКИ
// Одна вкладка в две колонки, как в клиенте League of Legends: слева —
// указатель разделов (он же показывает текущее значение), справа — сами
// настройки одним прокручиваемым столбцом. Клик по разделу плавно
// подводит его к верху, а при прокрутке подсветка следует за содержимым.

enum _Section {
  music,
  hotkeys,
  language,
  interface,
  skins,
  sleep,
  equalizer,
  discord,
  other,
}

extension _SectionInfo on _Section {
  String get title => switch (this) {
    _Section.music => L10n.t("Музыка", "Music"),
    _Section.hotkeys => L10n.t("Горячие клавиши", "Hotkeys"),
    _Section.language => L10n.t("Язык", "Language"),
    _Section.interface => L10n.t("Интерфейс", "Interface"),
    _Section.skins => L10n.t("Скины", "Skins"),
    _Section.sleep => L10n.t("Таймер сна", "Sleep timer"),
    _Section.equalizer => L10n.t("Эквалайзер", "Equalizer"),
    _Section.discord => L10n.t("Discord", "Discord"),
    _Section.other => L10n.t("Остальное", "Other"),
  };

  IconData get icon => switch (this) {
    _Section.music => Icons.library_music_outlined,
    _Section.hotkeys => Icons.keyboard_outlined,
    _Section.language => Icons.language_rounded,
    _Section.interface => Icons.zoom_out_map_rounded,
    _Section.skins => Icons.palette_outlined,
    _Section.sleep => Icons.bedtime_outlined,
    _Section.equalizer => Icons.graphic_eq_rounded,
    _Section.discord => Icons.forum_outlined,
    _Section.other => Icons.tune_rounded,
  };
}

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.playback,
    required this.settings,
    required this.library,
  });

  final PlaybackController playback;
  final AppSettings settings;
  final MusicLibrary library;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  static const double _guideWidth = 208;
  // Уже этой ширины две колонки не помещаются — указатель уезжает наверх.
  static const double _twoColumnBreakpoint = 700;

  final ScrollController _scroll = ScrollController();
  // Указатель разделов в узком окне: горизонтальная прокрутка.
  final ScrollController _guideScroll = ScrollController();
  final Map<_Section, GlobalKey> _keys = {
    for (final section in _Section.values) section: GlobalKey(),
  };
  // Ключи пунктов верхнего указателя: по ним горизонтальная лента сама
  // подкручивается к активному разделу.
  final Map<_Section, GlobalKey> _guideKeys = {
    for (final section in _Section.values) section: GlobalKey(),
  };

  _Section _active = _Section.music;
  // На телефоне горячие клавиши, свои скины и шаг перемотки не нужны:
  // эти разделы просто не показываем.
  List<_Section> get _sections => [
    _Section.music,
    if (!isMobilePlatform) _Section.hotkeys,
    _Section.language,
    _Section.interface,
    _Section.skins,
    _Section.sleep,
    _Section.equalizer,
    _Section.discord,
    if (!isMobilePlatform) _Section.other,
  ];
  // Пока идёт плавный переход по клику, подсветку ведём за кликом, а не
  // за промежуточной прокруткой.
  bool _jumping = false;
  // Поле Application ID: храним контроллер, чтобы текст пережил перерисовки.
  late final TextEditingController _discordId;

  @override
  void initState() {
    super.initState();
    _discordId = TextEditingController(text: widget.settings.discordClientId);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncActive());
  }

  @override
  void dispose() {
    _discordId.dispose();
    _scroll.dispose();
    _guideScroll.dispose();
    super.dispose();
  }

  // Смещение раздела внутри прокрутки — через тот же механизм, которым
  // пользуется Scrollable.ensureVisible.
  double? _offsetOf(_Section section) {
    final context = _keys[section]?.currentContext;
    final object = context?.findRenderObject();
    if (object == null) return null;
    return RenderAbstractViewport.of(object)
        .getOffsetToReveal(object, 0)
        .offset;
  }

  void _syncActive() {
    if (!_scroll.hasClients) return;
    final current = _scroll.offset;
    var active = _sections.first;
    for (final section in _sections) {
      final offset = _offsetOf(section);
      if (offset == null) continue;
      if (offset <= current + 48) active = section;
    }
    if (active == _active) return;
    setState(() => _active = active);
    _revealGuide(active);
  }

  // Держим активный пункт в видимой части горизонтальной ленты. Это нужно
  // на телефоне: при прокрутке содержимого до «Таймера сна» фиолетовый
  // указатель не должен оставаться за правым краем.
  void _revealGuide(_Section section) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_guideScroll.hasClients) return;
      final target = _guideKeys[section]?.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _jumpTo(_Section section) async {
    final target = _keys[section]?.currentContext;
    if (target == null) return;
    setState(() {
      _active = section;
      _jumping = true;
    });
    _revealGuide(section);
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: 0,
    );
    if (!mounted) return;
    // Подсветку оставляем на выбранном разделе: у последнего раздела
    // прокрутка может упереться в низ, и пересчёт сбил бы её на предыдущий.
    _jumping = false;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, left: 12),
      // Настройки и библиотека меняются из разных мест: язык и скин — из
      // этого экрана, путь к музыке — после выбора папки. Слушаем оба, чтобы
      // новый путь и число треков появлялись сразу, без переключения вкладок.
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.settings, widget.library]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= _twoColumnBreakpoint;
            if (twoColumns) {
              // Широкое окно не растягивает карточки на всю ширину:
              // читаемая колонка остаётся в пределах 760 пикселей.
              final contentWidth = math.min(
                constraints.maxWidth - _guideWidth - 26,
                760.0,
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: _guideWidth, child: _guide(vertical: true)),
                  const SizedBox(width: 26),
                  SizedBox(width: contentWidth, child: _content()),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // На телефоне указатель оставляем одной строкой с
                // горизонтальной прокруткой: восемь строк съели бы весь
                // экран. В чуть более широком окне он переносится.
                _guide(vertical: false, wrap: constraints.maxWidth >= 520),
                const SizedBox(height: 14),
                Expanded(child: _content()),
              ],
            );
          },
        ),
      ),
    );
  }

  // ЛЕВЫЙ УКАЗАТЕЛЬ
  // Значение справа от раздела живёт своей жизнью: таймер сна тикает, шаг
  // перемотки меняется ползунком.
  Widget _guide({required bool vertical, bool wrap = true}) {
    return ListenableBuilder(
      listenable: widget.playback,
      builder: (context, _) {
        final items = <Widget>[
          for (final section in _sections)
            Padding(
              padding: EdgeInsets.only(
                bottom: vertical ? 2 : 0,
                right: vertical ? 0 : 8,
              ),
              child: _GuideItem(
                key: _guideKeys[section],
                section: section,
                active: section == _active,
                value: _valueOf(section),
                vertical: vertical,
                onTap: () => _jumpTo(section),
              ),
            ),
        ];

        if (!vertical) {
          if (wrap) {
            // Достаточно места: все разделы видны сразу, без прокрутки.
            return Wrap(spacing: 0, runSpacing: 2, children: items);
          }
          // Узкое окно: одна строка с горизонтальной прокруткой. Колесо
          // мыши тоже листает её, иначе на десктопе до правых разделов
          // было бы не добраться.
          return Listener(
            onPointerSignal: (event) {
              if (event is! PointerScrollEvent || !_guideScroll.hasClients) {
                return;
              }
              final delta = event.scrollDelta.dy != 0
                  ? event.scrollDelta.dy
                  : event.scrollDelta.dx;
              if (delta == 0) return;
              final max = _guideScroll.position.maxScrollExtent;
              _guideScroll.jumpTo(
                (_guideScroll.offset + delta).clamp(0.0, max),
              );
            },
            child: SingleChildScrollView(
              controller: _guideScroll,
              scrollDirection: Axis.horizontal,
              child: Row(children: items),
            ),
          );
        }
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          ),
        );
      },
    );
  }

  String _valueOf(_Section section) {
    switch (section) {
      case _Section.music:
        final count = widget.library.userTracks.length;
        return count == 0 ? L10n.t("Пусто", "Empty") : "$count";
      case _Section.hotkeys:
        return "";
      case _Section.language:
        return widget.settings.language.badge;
      case _Section.interface:
        return "${(widget.settings.uiScale * 100).round()}%";
      case _Section.skins:
        return widget.settings.skinLabel;
      case _Section.sleep:
        final left = widget.playback.sleepRemaining;
        return left == null ? L10n.t("Выкл", "Off") : _clock(left);
      case _Section.equalizer:
        return widget.settings.eqPresetLabel(widget.settings.eqPreset);
      case _Section.discord:
        return widget.settings.discordEnabled
            ? L10n.t("Вкл", "On")
            : L10n.t("Выкл", "Off");
      case _Section.other:
        return L10n.seconds(widget.settings.skipSeconds);
    }
  }

  String _clock(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, "0");
    return "$minutes:$seconds";
  }

  // ПРАВАЯ КОЛОНКА
  Widget _content() {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 && !_jumping) _syncActive();
        return false;
      },
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.only(right: 6, bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final section in _sections)
              _section(section, switch (section) {
                _Section.music => _music(),
                _Section.hotkeys => _hotkeys(),
                _Section.language => _language(),
                _Section.interface => _interface(),
                _Section.skins => _skins(),
                _Section.sleep => _sleep(),
                _Section.equalizer => _equalizer(),
                _Section.discord => _discord(),
                _Section.other => _other(),
              }),
          ],
        ),
      ),
    );
  }

  Widget _section(_Section section, Widget child) {
    return Padding(
      key: _keys[section],
      padding: const EdgeInsets.only(bottom: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionHeader(
            section: section,
            index: _sections.indexOf(section) + 1,
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  // МУЗЫКА
  // Папка, из которой библиотека читает треки. Смена пути — два вопроса:
  // сначала «вы уверены», потом «перенести файлы или только запомнить путь».
  Widget _music() {
    final library = widget.library;
    final count = library.userTracks.length;
    final path = library.storageDisplay;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        library.scansDevice
                            ? L10n.t(
                                "Музыка на телефоне",
                                "Music on this phone",
                              )
                            : L10n.t("Папка с музыкой", "Music folder"),
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _ValuePill(
                      count == 0
                          ? L10n.t("Пусто", "Empty")
                          : L10n.tracks(count),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  library.scansDevice
                      ? L10n.t(
                          "Треки из папок Download и Music (включая подпапки) "
                              "появляются в библиотеке сами.",
                          "Tracks from Download and Music (including subfolders) "
                              "show up in the library automatically.",
                        )
                      : library.supportsFolder
                      ? L10n.t(
                          "Всё, что лежит в этой папке, сразу появляется "
                              "в библиотеке.",
                          "Everything in this folder shows up in the library "
                              "right away.",
                        )
                      : L10n.t(
                          "В браузере папку выбрать нельзя: файлы хранятся "
                              "внутри приложения и переживают перезагрузку "
                              "страницы.",
                          "In the browser you cannot pick a folder: files live "
                              "inside the app and survive a page reload.",
                        ),
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.background.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: AppColors.border.withValues(alpha: 0.8),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        library.scansDevice
                            ? Icons.phone_android_rounded
                            : library.supportsFolder
                            ? Icons.folder_outlined
                            : Icons.cloud_outlined,
                        size: 15,
                        color: AppColors.purpleLight,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Tooltip(
                          message: library.scansDevice
                              ? library.deviceFolders.join('\n')
                              : path,
                          waitDuration: const Duration(milliseconds: 600),
                          child: Text(
                            path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: library.busy ? null : _addMusic,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: Text(L10n.t("Добавить музыку", "Add music")),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.purple,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: AppColors.border,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                    if (library.deviceAccessDenied)
                      OutlinedButton.icon(
                        onPressed: library.busy ? null : _grantMusicAccess,
                        icon: const Icon(Icons.lock_open_rounded, size: 16),
                        label: Text(L10n.t("Разрешить доступ", "Allow access")),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.ink,
                          side: BorderSide(color: AppColors.border),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                      ),
                    if (library.supportsFolder && !library.scansDevice)
                      OutlinedButton.icon(
                        onPressed: library.busy ? null : _changeFolder,
                        icon: const Icon(
                          Icons.drive_folder_upload_outlined,
                          size: 16,
                        ),
                        label: Text(L10n.t("Изменить папку", "Change folder")),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.ink,
                          disabledForegroundColor: AppColors.inkDim.withValues(
                            alpha: 0.45,
                          ),
                          side: BorderSide(color: AppColors.border),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                      ),
                    TextButton.icon(
                      onPressed: library.busy ? null : library.refresh,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: Text(L10n.t("Обновить", "Refresh")),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.purpleLight,
                        disabledForegroundColor: AppColors.inkDim.withValues(
                          alpha: 0.4,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (library.deviceAccessDenied) ...[
                  const SizedBox(height: 10),
                  Text(
                    L10n.t(
                      "Без доступа к аудиофайлам телефон не покажет музыку "
                          "из Download и Music.",
                      "Without audio access the phone cannot show music "
                          "from Download and Music.",
                    ),
                    style: TextStyle(
                      color: AppColors.danger,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ],
                if (library.busy) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    minHeight: 2,
                    color: AppColors.purple,
                    backgroundColor: AppColors.border,
                  ),
                ],
                if (library.error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    library.error!,
                    style: TextStyle(color: AppColors.danger, fontSize: 11.5),
                  ),
                ],
              ],
            ),
          ),
          const _Divider(),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 7, 16, 12),
            child: Text(
              library.scansDevice
                  ? L10n.t(
                      "MP3, WAV, M4A, AAC, FLAC, OGG, OPUS. Скачали трек в "
                          "Download — он появится здесь через несколько секунд.",
                      "MP3, WAV, M4A, AAC, FLAC, OGG, OPUS. Download a track "
                          "into Download and it appears here within seconds.",
                    )
                  : L10n.t(
                      "MP3, WAV, M4A, AAC, FLAC, OGG, OPUS. Примеры уже лежат в "
                          "этой папке — их можно переименовать или удалить.",
                      "MP3, WAV, M4A, AAC, FLAC, OGG, OPUS. The samples already "
                          "live in this folder — rename or delete them as you like.",
                    ),
              style: TextStyle(
                color: AppColors.inkDim,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ),
          const _Divider(),
          _crossfadeRow(widget.settings),
        ],
      ),
    );
  }

  // КРОССФЕЙД
  // Сколько секунд до конца трека начинать плавный переход в следующий.
  // 0 — привычная смена сразу после окончания.
  Widget _crossfadeRow(AppSettings settings) {
    final seconds = settings.crossfadeSeconds;
    final label = seconds == 0
        ? L10n.t("Выкл.", "Off")
        : L10n.t("$seconds с", "$seconds s");
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.t("Кроссфейд", "Crossfade"),
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      L10n.t(
                        "Плавно смешивает конец текущего трека с началом "
                            "следующего. 0 — обычная смена без наложения.",
                        "Smoothly blends the end of the current track into the "
                            "next one. 0 means a regular switch with no overlap.",
                      ),
                      style: TextStyle(
                        color: AppColors.inkDim,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _ValuePill(label),
            ],
          ),
          Slider(
            value: seconds.toDouble(),
            min: AppSettings.crossfadeMin.toDouble(),
            max: AppSettings.crossfadeMax.toDouble(),
            divisions: AppSettings.crossfadeMax - AppSettings.crossfadeMin,
            activeColor: AppColors.purple,
            inactiveColor: AppColors.border,
            label: label,
            onChanged: (value) => settings.setCrossfadeSeconds(value.round()),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                L10n.t("Выкл.", "Off"),
                style: TextStyle(color: AppColors.inkDim, fontSize: 10.5),
              ),
              Text(
                L10n.t(
                  "${AppSettings.crossfadeMax} с",
                  "${AppSettings.crossfadeMax} s",
                ),
                style: TextStyle(color: AppColors.inkDim, fontSize: 10.5),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Повторный запрос доступа к музыке: Android покажет диалог только если
  // пользователь ещё не запретил его навсегда (тогда поможет только
  // системные настройки, о чём честно сообщаем).
  Future<void> _grantMusicAccess() async {
    final granted = await ensureMediaAccess();
    if (!mounted) return;
    widget.library.setDeviceAccess(granted);
    if (!granted) {
      _toast(
        L10n.t(
          "Разрешите доступ к музыке в настройках Android",
          "Allow music access in Android settings",
        ),
      );
    }
  }

  Future<void> _addMusic() async {
    final added = await widget.library.pickAndAdd();
    if (!mounted) return;
    if (added > 0) {
      _toast(L10n.t("Добавлено треков: $added", "Tracks added: $added"));
    } else if (widget.library.error != null) {
      _toast(widget.library.error!);
    }
  }

  // Смена папки: выбор каталога, подтверждение, вопрос о переносе.
  Future<void> _changeFolder() async {
    final library = widget.library;
    final current = library.folder;
    String? picked;
    try {
      final uri = await FilePicker.pickDirectory(
        dialogTitle: L10n.t(
          "Выберите папку для музыки",
          "Choose a music folder",
        ),
        initialDirectory: current.isEmpty ? null : current,
      );
      // На диске uri.file → обычный путь; остальные схемы (content:// на
      // Android) оставляем строкой — так их понимает системный выбор.
      if (uri != null) {
        picked = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
      }
    } catch (_) {
      _toast(
        L10n.t(
          "Не удалось открыть выбор папки",
          "Could not open the folder picker",
        ),
      );
      return;
    }
    if (picked == null || picked.isEmpty || !mounted) return;
    if (picked == current) {
      _toast(
        L10n.t("Это уже текущая папка", "This is already the current folder"),
      );
      return;
    }
    final sure = await confirmDialog(
      context,
      title: L10n.t("Сменить папку с музыкой?", "Change the music folder?"),
      message: L10n.t(
        "Сейчас музыка лежит здесь:\n$current\n\nНовая папка:\n$picked",
        "Music is here right now:\n$current\n\nNew folder:\n$picked",
      ),
      confirm: L10n.t("Продолжить", "Continue"),
      cancel: L10n.t("Отмена", "Cancel"),
      danger: false,
    );
    if (!sure || !mounted) return;

    final move = await _askMove(current, picked);
    if (!mounted) return;
    final count = library.userTracks.length;
    await library.changeFolder(picked, moveFiles: move);
    if (!mounted) return;
    if (library.error != null) {
      _toast(library.error!);
      return;
    }
    _toast(
      move
          ? L10n.t(
              "Перенесено треков: $count. Библиотека теперь в новой папке",
              "Tracks moved: $count. The library is now in the new folder",
            )
          : L10n.t(
              "Путь изменён: новые треки будут сохраняться в новой папке",
              "Path changed: new tracks will be saved in the new folder",
            ),
    );
  }

  // Второй вопрос: переносить файлы или только запомнить новый путь.
  Future<bool> _askMove(String from, String to) async {
    final result = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => Dialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: AppColors.border),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  L10n.t("Перенести музыку?", "Move the music?"),
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  L10n.t(
                    "Перенести все треки из старой папки в новую? Файлы будут "
                        "скопированы, а затем удалены из старой папки. Если "
                        "оставить их на месте, изменится только путь: новые "
                        "файлы будут сохраняться уже в новой папке, а старые "
                        "останутся там, где лежат.",
                    "Move every track from the old folder into the new one? "
                        "Files are copied and then removed from the old folder. "
                        "If you leave them in place, only the path changes: new "
                        "files go to the new folder while the old ones stay "
                        "where they are.",
                  ),
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.inkDim,
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: Text(
                        L10n.t("Оставить на месте", "Leave in place"),
                      ),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.purple,
                        foregroundColor: Colors.white,
                        textStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: Text(L10n.t("Перенести", "Move")),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return result ?? false;
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.surface,
        content: Text(
          message,
          style: TextStyle(color: AppColors.ink, fontSize: 12.5),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ГОРЯЧИЕ КЛАВИШИ
  // Строка — одно действие. Клик открывает запись: нажмите любую
  // комбинацию, Esc отменяет, «Сбросить» возвращает стандартные клавиши.
  // Сворачивание закреплено за Esc: строка только для справки.
  Widget _hotkeys() {
    final settings = widget.settings;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < HotkeyAction.values.length; i++) ...[
            if (i > 0) const _Divider(),
            _HotkeyRow(
              action: HotkeyAction.values[i],
              binding: settings.hotkeyFor(HotkeyAction.values[i]),
              onTap: HotkeyAction.values[i].configurable
                  ? () => _recordHotkey(HotkeyAction.values[i])
                  : null,
            ),
          ],
          const _Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(
                      "Нажмите на строку и введите своё сочетание — можно "
                          "добавить Ctrl, Alt, Shift или Win.",
                      "Click a row and press your own combination — you can "
                          "add Ctrl, Alt, Shift or Win.",
                    ),
                    style: TextStyle(
                      color: AppColors.inkDim,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: settings.hotkeysAreDefault
                      ? null
                      : settings.resetHotkeys,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.purpleLight,
                    disabledForegroundColor: AppColors.inkDim.withValues(
                      alpha: 0.4,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: Text(L10n.t("Сбросить", "Reset")),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Запись новой комбинации. Окно само слушает клавиатуру, а общий
  // обработчик на это время выключается: иначе нажатая клавиша успевала бы
  // выполнить своё действие (громкость, пауза) прямо во время назначения.
  Future<void> _recordHotkey(HotkeyAction action) async {
    final settings = widget.settings;
    final current = settings.hotkeyFor(action);
    if (current == null) return;
    settings.hotkeyRecording = true;
    HotkeyBinding? binding;
    try {
      binding = await showDialog<HotkeyBinding>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.62),
        builder: (context) => _HotkeyDialog(
          action: action,
          current: current,
          conflictOf: (candidate) {
            final owner = settings.actionFor(candidate);
            return owner == null || owner == action ? null : owner.title;
          },
        ),
      );
    } finally {
      settings.hotkeyRecording = false;
    }
    if (binding == null || !mounted) return;
    settings.setHotkey(action, binding);
  }

  // ЯЗЫК
  Widget _language() {
    final current = widget.settings.language;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final language in AppLanguage.values)
            _LanguageTile(
              language: language,
              selected: language == current,
              onTap: () => widget.settings.setLanguage(language),
            ),
          const _Divider(),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 13),
            child: Text(
              L10n.t(
                "Переведён весь интерфейс. Выбор применяется сразу и "
                    "сохраняется после перезапуска.",
                "The whole interface is translated. The choice applies at once "
                    "and is kept after a restart.",
              ),
              style: TextStyle(
                color: AppColors.inkDim,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // СКИНЫ
  // Два встроенных варианта плюс папки пользователя, как в osu!: скин —
  // это набор картинок и skin.json в Документах, который можно менять
  // в любом редакторе и применять без перезапуска.
  Widget _skins() {
    final settings = widget.settings;
    final current = settings.skin;
    final customActive = settings.customSkin != null || settings.customColors;
    final manager = SkinManager.instance;
    final customs = manager.skins;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final dark = _SkinCard(
                  skin: AppSkin.dark,
                  title: L10n.t("Тёмный", "Dark"),
                  subtitle: L10n.t(
                    "Фиолетовый на почти чёрном",
                    "Purple on near-black",
                  ),
                  selected: !customActive && current == AppSkin.dark,
                  onTap: () => settings.setSkin(AppSkin.dark),
                );
                final light = _SkinCard(
                  skin: AppSkin.light,
                  title: L10n.t("Белый", "White"),
                  subtitle: L10n.t(
                    "Тот же фиолетовый на светлом",
                    "The same purple on light",
                  ),
                  selected: !customActive && current == AppSkin.light,
                  onTap: () => settings.setSkin(AppSkin.light),
                );
                if (constraints.maxWidth < 360) {
                  return Column(
                    children: [dark, const SizedBox(height: 10), light],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: dark),
                    const SizedBox(width: 10),
                    Expanded(child: light),
                  ],
                );
              },
            ),
          ),
          const _Divider(),
          _customColorsSection(settings),
          if (!isMobilePlatform) ...[
            const _Divider(),
            // СВОИ СКИНЫ
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          L10n.t("Свои скины", "Custom skins"),
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (manager.supported && customs.isNotEmpty)
                        Text(
                          "${customs.length}",
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    manager.supported
                        ? L10n.t(
                            "Папка с картинками и skin.json. Меняйте файлы "
                                "в любом редакторе, недостающие берутся "
                                "из встроенного набора.",
                            "A folder with images and skin.json. Edit the files "
                                "in any editor; missing ones fall back to the "
                                "built-in set.",
                          )
                        : L10n.t(
                            "Свои скины доступны в настольной версии: там "
                                "появляется папка с файлами.",
                            "Custom skins are available in the desktop app: "
                                "it creates an editable folder.",
                          ),
                    style: TextStyle(
                      color: AppColors.inkDim,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                  if (manager.supported && manager.rootPath != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Tooltip(
                        message: manager.rootPath!,
                        waitDuration: const Duration(milliseconds: 500),
                        child: Row(
                          children: [
                            Icon(
                              Icons.folder_outlined,
                              size: 13,
                              color: AppColors.purpleLight,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                manager.rootPath!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppColors.purpleLight,
                                  fontSize: 10.5,
                                  height: 1.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (manager.supported) ...[
                    if (customs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          L10n.t(
                            "Пока пусто. Нажмите «Создать скин» — откроется "
                                "папка с готовым набором файлов.",
                            "Nothing here yet. Press “New skin” to open a "
                                "folder with a ready-made file set.",
                          ),
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Column(
                          children: [
                            for (var i = 0; i < customs.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              _CustomSkinTile(
                                skin: customs[i],
                                selected:
                                    settings.customSkin == customs[i].folder,
                                onTap: () => settings.setCustomSkin(customs[i]),
                                onOpen: () => manager.openSkin(customs[i]),
                                onDelete: () => _deleteCustomSkin(customs[i]),
                              ),
                            ],
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _SkinAction(
                          icon: Icons.folder_open_rounded,
                          label: L10n.t("Открыть папку", "Open folder"),
                          onTap: manager.openRoot,
                        ),
                        _SkinAction(
                          icon: Icons.add_rounded,
                          label: L10n.t("Создать скин", "New skin"),
                          onTap: _createSkin,
                        ),
                        _SkinAction(
                          icon: Icons.refresh_rounded,
                          label: L10n.t("Обновить", "Refresh"),
                          onTap: settings.reloadSkins,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          const _Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 13),
            child: Text(
              L10n.t(
                "Скин применяется сразу ко всему приложению: меню, плеер, "
                    "диалоги и настройки.",
                "The skin applies to the whole app at once: menu, player, "
                    "dialogs and settings.",
              ),
              style: TextStyle(
                color: AppColors.inkDim,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // СВОИ ЦВЕТА
  // Основной цвет — акцент (кнопки, полосы, выделение), второстепенный —
  // фон. Остальные оттенки выводятся автоматически, поэтому тема остаётся
  // читаемой и на светлом, и на тёмном фоне.
  Widget _customColorsSection(AppSettings settings) {
    final primary = _ColorChoice(
      label: L10n.t("Основной цвет", "Primary color"),
      color: settings.customPrimary,
      onTap: () async {
        final picked = await _pickColor(
          title: L10n.t("Основной цвет", "Primary color"),
          initial: settings.customPrimary,
        );
        if (picked != null) settings.setCustomPrimary(picked);
      },
    );
    final secondary = _ColorChoice(
      label: L10n.t("Второстепенный цвет", "Secondary color"),
      color: settings.customSecondary,
      onTap: () async {
        final picked = await _pickColor(
          title: L10n.t("Второстепенный цвет", "Secondary color"),
          initial: settings.customSecondary,
        );
        if (picked != null) settings.setCustomSecondary(picked);
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          L10n.t("Свои цвета", "Custom colors"),
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          L10n.t(
                            "Выберите основной (акцент) и второстепенный (фон) "
                                "цвет — остальные оттенки подстроятся сами.",
                            "Pick a primary (accent) and secondary (background) "
                                "color — the other shades follow automatically.",
                          ),
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 12,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Switch(
                    value: settings.customColors,
                    onChanged: settings.setCustomColors,
                    activeThumbColor: AppColors.purple,
                    activeTrackColor: AppColors.purple.withValues(alpha: 0.45),
                    inactiveThumbColor: AppColors.inkDim,
                    inactiveTrackColor: AppColors.border,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 360) {
                    return Column(
                      children: [primary, const SizedBox(height: 8), secondary],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: primary),
                      const SizedBox(width: 8),
                      Expanded(child: secondary),
                    ],
                  );
                },
              ),
              if (!settings.customColors)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: Text(
                    L10n.t(
                      "Нажмите на любой цвет, чтобы включить свои цвета.",
                      "Tap any color to turn custom colors on.",
                    ),
                    style: TextStyle(
                      color: AppColors.inkDim,
                      fontSize: 11,
                      height: 1.35,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const _Divider(),
        // Дополнительный переключатель: свечение обложки позади меню и
        // плеера. Его цвет теперь берётся из основного цвета, а не из
        // жёстко зашитого фиолетового.
        _Row(
          title: L10n.t("Градиент на фоне", "Gradient background"),
          subtitle: L10n.t(
            "Мягкое свечение обложки позади меню и плеера в цветах "
                "основного цвета. Выключите для ровного фона.",
            "A soft cover glow behind the menu and player in the primary "
                "color. Turn off for a flat background.",
          ),
          trailing: Switch(
            value: settings.backgroundGradient,
            onChanged: settings.setBackgroundGradient,
            activeThumbColor: AppColors.purple,
            activeTrackColor: AppColors.purple.withValues(alpha: 0.45),
            inactiveThumbColor: AppColors.inkDim,
            inactiveTrackColor: AppColors.border,
          ),
        ),
      ],
    );
  }

  Future<Color?> _pickColor({required String title, required Color initial}) {
    return showDialog<Color>(
      context: context,
      builder: (_) => _ColorPickerDialog(title: title, initial: initial),
    );
  }

  Future<void> _deleteCustomSkin(CustomSkin skin) async {
    final wasActive = widget.settings.customSkin == skin.folder;
    final sure = await confirmDialog(
      context,
      title: L10n.t("Удалить скин?", "Delete this skin?"),
      message: L10n.t(
        "Папка «${skin.name}» и все её файлы будут удалены с диска. "
            "Это действие нельзя отменить.",
        "The folder “${skin.name}” and all its files will be deleted from "
            "disk. This cannot be undone.",
      ),
      confirm: L10n.t("Удалить", "Delete"),
      cancel: L10n.t("Отмена", "Cancel"),
      danger: true,
    );
    if (!sure || !mounted) return;
    final removed = await widget.settings.deleteCustomSkin(skin);
    if (!mounted) return;
    _toast(
      removed
          ? wasActive
                ? L10n.t(
                    "Скин удалён. Включена встроенная тема.",
                    "Skin deleted. The built-in theme is on.",
                  )
                : L10n.t("Скин удалён", "Skin deleted")
          : L10n.t(
              "Не удалось удалить папку скина",
              "Could not delete the skin folder",
            ),
    );
  }

  // Окно создания папки-шаблона.
  Future<void> _createSkin() async {
    final controller = TextEditingController(
      text: L10n.t("Мой скин", "My skin"),
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(Icons.palette_outlined, size: 20, color: AppColors.purple),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                L10n.t("Новый скин", "New skin"),
                style: TextStyle(color: AppColors.ink, fontSize: 17),
              ),
            ),
          ],
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          onSubmitted: (value) => Navigator.of(context).pop(value),
          style: TextStyle(color: AppColors.ink, fontSize: 14),
          decoration: InputDecoration(
            hintText: L10n.t("Название скина", "Skin name"),
            hintStyle: TextStyle(color: AppColors.inkDim, fontSize: 13),
            filled: true,
            fillColor: AppColors.background.withValues(alpha: 0.6),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: AppColors.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: AppColors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: AppColors.purple),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(foregroundColor: AppColors.inkDim),
            child: Text(L10n.t("Отмена", "Cancel")),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.purple,
              foregroundColor: Colors.white,
            ),
            child: Text(L10n.t("Создать", "Create")),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = name?.trim() ?? "";
    if (trimmed.isEmpty) return;
    final created = await widget.settings.createCustomSkin(trimmed);
    if (!mounted || created != null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          L10n.t(
            "Не удалось создать папку скина.",
            "Could not create the skin folder.",
          ),
        ),
      ),
    );
  }

  // ИНТЕРФЕЙС
  // Масштаб меняется и здесь, и колесом с зажатым Alt в любом месте
  // приложения. Значение живёт в AppSettings, поэтому меняется всё сразу.
  Widget _interface() {
    final settings = widget.settings;
    final scale = settings.uiScale;
    final percent = (scale * 100).round();
    final standard = (settings.defaultUiScale * 100).round();
    final phone = isMobilePlatform && MediaQuery.sizeOf(context).width < 700;
    final canZoomOut = scale > AppSettings.scaleMin + 0.001;
    final canZoomIn = scale < AppSettings.scaleMax - 0.001;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        L10n.t("Масштаб интерфейса", "Interface scale"),
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _ValuePill("$percent %"),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  L10n.t(
                    "Alt + колесо мыши меняет масштаб в любом месте "
                        "приложения.",
                    "Alt + mouse wheel changes the scale anywhere in the app.",
                  ),
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _StepButton(
                      icon: Icons.remove_rounded,
                      onTap: canZoomOut
                          ? () => settings.setUiScale(
                              scale - AppSettings.scaleStep,
                            )
                          : null,
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: _sliderTheme(),
                        child: Slider(
                          value: scale,
                          min: AppSettings.scaleMin,
                          max: AppSettings.scaleMax,
                          divisions:
                              ((AppSettings.scaleMax - AppSettings.scaleMin) /
                                      AppSettings.scaleStep)
                                  .round(),
                          onChanged: settings.setUiScale,
                        ),
                      ),
                    ),
                    _StepButton(
                      icon: Icons.add_rounded,
                      onTap: canZoomIn
                          ? () => settings.setUiScale(
                              scale + AppSettings.scaleStep,
                            )
                          : null,
                    ),
                  ],
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "${(AppSettings.scaleMin * 100).round()} %",
                        style: TextStyle(color: AppColors.inkDim, fontSize: 10),
                      ),
                      Text(
                        "150 %",
                        style: TextStyle(color: AppColors.inkDim, fontSize: 10),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  phone
                      ? L10n.t(
                          "На телефонах удобнее 50–80 %. Ползунок можно "
                              "сдвинуть вверх, если экран крупный.",
                          "On phones 50–80 % is the comfortable range. "
                              "Raise it if your screen is large.",
                        )
                      : L10n.t(
                          "На больших экранах рекомендуем 100 % и выше.",
                          "On larger screens 100 % and above are recommended.",
                        ),
                  style: TextStyle(
                    color: AppColors.purpleLight,
                    fontSize: 11.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const _Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(
                      "Стандарт для этого экрана — $standard %",
                      "Default for this screen — $standard %",
                    ),
                    style: TextStyle(color: AppColors.inkDim, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: percent == standard ? null : settings.resetUiScale,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.purpleLight,
                    disabledForegroundColor: AppColors.inkDim.withValues(
                      alpha: 0.4,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: Text(L10n.t("Сбросить", "Reset")),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ТАЙМЕР СНА
  Widget _sleep() {
    final playback = widget.playback;
    return _Card(
      child: ListenableBuilder(
        listenable: playback,
        builder: (context, _) {
          final selected = playback.sleepTimer;
          final left = playback.sleepRemaining;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 15, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      L10n.t(
                        "Остановить воспроизведение через",
                        "Stop playback after",
                      ),
                      style: TextStyle(color: AppColors.inkDim, fontSize: 12.5),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _Chip(
                          label: L10n.t("Выкл", "Off"),
                          selected: selected == null,
                          onTap: () => playback.setSleepTimer(null),
                        ),
                        for (final minutes in const [5, 10, 15, 30, 45, 60])
                          _Chip(
                            label: L10n.minutes(minutes),
                            selected: selected == Duration(minutes: minutes),
                            onTap: () => playback.setSleepTimer(
                              Duration(minutes: minutes),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (left != null) ...[
                const _Divider(),
                _Row(
                  title: L10n.t("Осталось", "Time left"),
                  subtitle: L10n.t(
                    "Плеер встанет на паузу, позиция в треке сохранится.",
                    "The player will pause and keep the position in the track.",
                  ),
                  trailing: Text(
                    _clock(left),
                    style: TextStyle(
                      color: AppColors.purpleLight,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  // ЭКВАЛАЙЗЕР
  Widget _equalizer() {
    final settings = widget.settings;
    final bands = settings.eqBands;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final name in AppSettings.eqPresets.keys)
                  _Chip(
                    label: settings.eqPresetLabel(name),
                    selected: settings.eqPreset == name,
                    onTap: () => settings.applyEqPreset(name),
                  ),
              ],
            ),
          ),
          const _Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (var i = 0; i < bands.length; i++)
                  _EqBand(
                    label: AppSettings.eqLabels[i],
                    value: bands[i],
                    onChanged: (value) => settings.setEqBand(i, value),
                  ),
              ],
            ),
          ),
          const _Divider(),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 13),
            child: Text(
              isAndroidPlatform || isWindowsPlatform
                  ? L10n.t(
                      "Полосы применяются к звуку сразу, во время "
                          "воспроизведения.",
                      "Bands apply to the sound right away, during playback.",
                    )
                  : L10n.t(
                      "Обработка звука включена в Android- и Windows-версиях: "
                          "на этой платформе полосы пока только сохраняются.",
                      "Audio processing is available in the Android and Windows "
                          "builds: on this platform the bands are only stored "
                          "for now.",
                    ),
              style: TextStyle(
                color: AppColors.inkDim,
                fontSize: 11.5,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ОСТАЛЬНОЕ
  // DISCORD RICH PRESENCE
  // Активность «слушает verve» и текущий трек. Application ID вставляется
  // вручную: он принадлежит приложению, созданному в Discord Developer Portal.
  Widget _discord() {
    final settings = widget.settings;
    // На телефоне Discord не принимает активность от сторонних приложений:
    // локального RPC, как в Windows, там нет. Вместо ложного переключателя
    // честно объясняем, где смотреть трек.
    if (isMobilePlatform) {
      return _Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 17,
                color: AppColors.purpleLight,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  L10n.t(
                    "На телефоне Discord не позволяет другим приложениям "
                        "показывать статус «слушает». Трек, обложка и "
                        "управление видны в системной панели и на экране "
                        "блокировки.",
                    "On phones Discord does not let other apps show a "
                        "“listening” status. The track, cover and controls are "
                        "available in the system media panel and on the lock "
                        "screen.",
                  ),
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final enabled = settings.discordEnabled;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            title: L10n.t("Rich Presence", "Rich Presence"),
            subtitle: L10n.t(
              "Показывать в Discord, что вы слушаете, и текущий трек.",
              "Show what you are listening to and the current track in Discord.",
            ),
            trailing: Switch(
              value: enabled,
              onChanged: settings.setDiscordEnabled,
              activeThumbColor: Colors.white,
              activeTrackColor: AppColors.purple,
              inactiveThumbColor: AppColors.inkDim,
              inactiveTrackColor: AppColors.surface,
            ),
          ),
          if (enabled) ...[
            const _Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Application ID",
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 7),
                  TextField(
                    controller: _discordId,
                    onChanged: settings.setDiscordClientId,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: AppColors.ink, fontSize: 13),
                    cursorColor: AppColors.purpleLight,
                    decoration: InputDecoration(
                      hintText: "123456789012345678",
                      hintStyle: TextStyle(
                        color: AppColors.inkDim,
                        fontSize: 13,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: AppColors.surface.withValues(alpha: 0.5),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: AppColors.border.withValues(alpha: 0.7),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: AppColors.purpleLight),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    L10n.t(
                      "Создайте приложение на discord.com/developers/applications "
                          "и вставьте его Application ID.",
                      "Create an app at discord.com/developers/applications "
                          "and paste its Application ID.",
                    ),
                    style: TextStyle(
                      color: AppColors.inkDim,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ValueListenableBuilder<DiscordStatus>(
                    valueListenable: DiscordPresence.instance.status,
                    builder: (context, status, _) {
                      final ok = status == DiscordStatus.connected;
                      return Row(
                        children: [
                          Icon(
                            ok
                                ? Icons.check_circle_outline_rounded
                                : Icons.info_outline_rounded,
                            size: 15,
                            color: ok
                                ? AppColors.purpleLight
                                : AppColors.inkDim,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _discordStatusText(status),
                              style: TextStyle(
                                color: ok
                                    ? AppColors.purpleLight
                                    : AppColors.inkDim,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _discordStatusText(DiscordStatus status) {
    return switch (status) {
      DiscordStatus.off => L10n.t("Выключено", "Off"),
      DiscordStatus.needId => L10n.t(
        "Вставьте Application ID",
        "Paste your Application ID",
      ),
      DiscordStatus.connecting => L10n.t(
        "Подключаемся к Discord…",
        "Connecting to Discord…",
      ),
      DiscordStatus.connected => L10n.t(
        "Подключено — статус обновляется",
        "Connected — status is updating",
      ),
      DiscordStatus.discordClosed => L10n.t(
        "Discord не запущен — ждём",
        "Discord is not running — waiting",
      ),
      DiscordStatus.invalidId => L10n.t(
        "Discord отклонил Application ID",
        "Discord rejected the Application ID",
      ),
      DiscordStatus.unsupported => L10n.t(
        "Доступно только в настольной версии",
        "Desktop only",
      ),
    };
  }

  Widget _other() {
    final settings = widget.settings;
    final seconds = settings.skipSeconds;
    final canStepDown = seconds > AppSettings.skipMin;
    final canStepUp = seconds < AppSettings.skipMax;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        L10n.t("Шаг перемотки", "Seek step"),
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _ValuePill(L10n.seconds(seconds)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  L10n.t(
                    "Сколько секунд пропускать стрелками ← → в плеере.",
                    "How many seconds the ← → arrows skip in the player.",
                  ),
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _StepButton(
                      icon: Icons.remove_rounded,
                      onTap: canStepDown
                          ? () => settings.setSkipSeconds(
                              seconds - AppSettings.skipIncrement,
                            )
                          : null,
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: _sliderTheme(),
                        child: Slider(
                          value: seconds.toDouble(),
                          min: AppSettings.skipMin.toDouble(),
                          max: AppSettings.skipMax.toDouble(),
                          divisions:
                              (AppSettings.skipMax - AppSettings.skipMin) ~/
                              AppSettings.skipIncrement,
                          onChanged: (value) =>
                              settings.setSkipSeconds(value.round()),
                        ),
                      ),
                    ),
                    _StepButton(
                      icon: Icons.add_rounded,
                      onTap: canStepUp
                          ? () => settings.setSkipSeconds(
                              seconds + AppSettings.skipIncrement,
                            )
                          : null,
                    ),
                  ],
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        L10n.seconds(5),
                        style: TextStyle(color: AppColors.inkDim, fontSize: 10),
                      ),
                      Text(
                        L10n.seconds(120),
                        style: TextStyle(color: AppColors.inkDim, fontSize: 10),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const _Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    L10n.t(
                      "Обычное значение — 10 секунд",
                      "The usual value is 10 seconds",
                    ),
                    style: TextStyle(color: AppColors.inkDim, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: seconds == 10
                      ? null
                      : () => settings.setSkipSeconds(10),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.purpleLight,
                    disabledForegroundColor: AppColors.inkDim.withValues(
                      alpha: 0.4,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  child: Text(L10n.t("Сбросить", "Reset")),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  SliderThemeData _sliderTheme() {
    return SliderThemeData(
      trackHeight: 3,
      activeTrackColor: AppColors.purple,
      inactiveTrackColor: AppColors.border,
      thumbColor: Colors.white,
      overlayColor: AppColors.purple.withValues(alpha: 0.16),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      trackShape: const RoundedRectSliderTrackShape(),
    );
  }
}

// Заголовок раздела: акцентная черта, название и номер.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.section, required this.index});

  final _Section section;
  final int index;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 3,
          height: 20,
          decoration: BoxDecoration(
            color: AppColors.purple,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Text(
          section.title,
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 21,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.2,
          ),
        ),
        const Spacer(),
        Text(
          index.toString().padLeft(2, "0"),
          style: TextStyle(
            color: AppColors.inkDim.withValues(alpha: 0.45),
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

// Пункт левого указателя. Вертикальный вариант — строка на всю ширину,
// узкий — компактная пилюля в горизонтальной ленте.
class _GuideItem extends StatefulWidget {
  const _GuideItem({
    super.key,
    required this.section,
    required this.active,
    required this.value,
    required this.vertical,
    required this.onTap,
  });

  final _Section section;
  final bool active;
  final String value;
  final bool vertical;
  final VoidCallback onTap;

  @override
  State<_GuideItem> createState() => _GuideItemState();
}

class _GuideItemState extends State<_GuideItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final vertical = widget.vertical;
    final foreground = active ? AppColors.ink : AppColors.inkDim;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: EdgeInsets.symmetric(
            horizontal: 9,
            vertical: vertical ? 10 : 8,
          ),
          decoration: BoxDecoration(
            color: active
                ? AppColors.surface.withValues(alpha: 0.85)
                : (_hover
                      ? AppColors.surface.withValues(alpha: 0.4)
                      : Colors.transparent),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: vertical ? MainAxisSize.max : MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 3,
                height: 16,
                decoration: BoxDecoration(
                  color: active ? AppColors.purple : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 9),
              Icon(
                widget.section.icon,
                size: 16,
                color: active ? AppColors.purpleLight : foreground,
              ),
              const SizedBox(width: 9),
              if (vertical)
                Expanded(child: _label(foreground))
              else
                _label(foreground),
              if (widget.value.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  widget.value,
                  style: TextStyle(
                    color: active
                        ? AppColors.purpleLight
                        : AppColors.inkDim.withValues(alpha: 0.75),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(Color foreground) {
    return Text(
      widget.section.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: foreground,
        fontSize: 13,
        fontWeight: widget.active ? FontWeight.w700 : FontWeight.w500,
      ),
    );
  }
}

// Карточка раздела.
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.55)),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(18), child: child),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1,
      margin: const EdgeInsets.only(left: 16),
      color: AppColors.border.withValues(alpha: 0.5),
    );
  }
}

// Строка «название + подпись слева, управление справа».
class _Row extends StatelessWidget {
  const _Row({required this.title, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      color: AppColors.inkDim,
                      fontSize: 12,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 14), trailing!],
        ],
      ),
    );
  }
}

class _Keycap extends StatelessWidget {
  const _Keycap(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 26),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.background.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: AppColors.ink,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

// Строка горячей клавиши: действие, подсказка и текущая комбинация.
// Клик по строке открывает запись новой комбинации. Если onTap == null,
// действие закреплено за кнопкой (сворачивание): строку не меняем.
class _HotkeyRow extends StatefulWidget {
  const _HotkeyRow({
    required this.action,
    required this.binding,
    required this.onTap,
  });

  final HotkeyAction action;
  final HotkeyBinding? binding;
  final VoidCallback? onTap;

  @override
  State<_HotkeyRow> createState() => _HotkeyRowState();
}

class _HotkeyRowState extends State<_HotkeyRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final locked = widget.onTap == null;
    final hover = _hover && !locked;
    return MouseRegion(
      cursor: locked ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) {
        if (!locked) setState(() => _hover = true);
      },
      onExit: (_) {
        if (_hover) setState(() => _hover = false);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          color: hover
              ? AppColors.purple.withValues(alpha: 0.08)
              : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Opacity(
            opacity: locked ? 0.48 : 1,
            child: Row(
              children: [
                Icon(
                  widget.action.icon,
                  size: 17,
                  color: hover ? AppColors.purpleLight : AppColors.inkDim,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.action.title,
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.action.hint,
                        style: TextStyle(
                          color: AppColors.inkDim,
                          fontSize: 12,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _Keycap(widget.binding?.label ?? "—"),
                if (!locked) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.edit_outlined,
                    size: 14,
                    color: hover
                        ? AppColors.purpleLight
                        : AppColors.inkDim.withValues(alpha: 0.7),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ОКНО ЗАПИСИ КОМБИНАЦИИ
// Пока оно открыто, клавиатуру слушает только оно: нажали сочетание —
// назначили, Esc — отменили, занятое сочетание — показываем, кем занято.
class _HotkeyDialog extends StatefulWidget {
  const _HotkeyDialog({
    required this.action,
    required this.current,
    required this.conflictOf,
  });

  final HotkeyAction action;
  final HotkeyBinding current;
  final String? Function(HotkeyBinding) conflictOf;

  @override
  State<_HotkeyDialog> createState() => _HotkeyDialogState();
}

class _HotkeyDialogState extends State<_HotkeyDialog> {
  String _held = "";
  String? _conflict;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  String _modifiers() {
    final keyboard = HardwareKeyboard.instance;
    return HotkeyBinding.modifiersLabel(
      ctrl: keyboard.isControlPressed,
      alt: keyboard.isAltPressed,
      shift: keyboard.isShiftPressed,
      meta: keyboard.isMetaPressed,
    );
  }

  bool _handleKey(KeyEvent event) {
    if (_done) return true;
    if (event is KeyUpEvent) {
      final held = _modifiers();
      if (held != _held) setState(() => _held = held);
      return true;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return true;
    final binding = HotkeyBinding.fromEvent(event);
    if (binding == null) {
      // Нажат только модификатор — показываем, что уже зажато.
      setState(() => _held = _modifiers());
      return true;
    }
    if (event is KeyRepeatEvent) return true;
    if (binding.key == LogicalKeyboardKey.escape && !binding.hasModifiers) {
      _done = true;
      Navigator.of(context).pop();
      return true;
    }
    if (binding == widget.current) {
      _done = true;
      Navigator.of(context).pop(binding);
      return true;
    }
    final conflict = widget.conflictOf(binding);
    if (conflict != null) {
      setState(
        () => _conflict = L10n.t(
          "«${binding.label}» уже занято: $conflict",
          "«${binding.label}» is already taken: $conflict",
        ),
      );
      return true;
    }
    _done = true;
    Navigator.of(context).pop(binding);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _held.isEmpty;
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    widget.action.icon,
                    size: 18,
                    color: AppColors.purpleLight,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.action.title,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                L10n.t(
                  "Нажмите новое сочетание клавиш",
                  "Press a new key combination",
                ),
                style: TextStyle(color: AppColors.inkDim, fontSize: 12.5),
              ),
              const SizedBox(height: 16),
              Container(
                height: 82,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.background.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: waiting
                        ? AppColors.border
                        : AppColors.purple.withValues(alpha: 0.7),
                  ),
                ),
                child: Text(
                  waiting ? "…" : "$_held + …",
                  style: TextStyle(
                    color: waiting ? AppColors.inkDim : AppColors.purpleLight,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_conflict != null)
                Text(
                  _conflict!,
                  style: TextStyle(
                    color: AppColors.danger,
                    fontSize: 12,
                    height: 1.35,
                  ),
                )
              else
                Text(
                  L10n.t(
                    "Сейчас: ${widget.current.label}",
                    "Current: ${widget.current.label}",
                  ),
                  style: TextStyle(color: AppColors.inkDim, fontSize: 12),
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      L10n.t("Esc — отмена", "Esc — cancel"),
                      style: TextStyle(color: AppColors.inkDim, fontSize: 11.5),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.purpleLight,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(L10n.t("Отмена", "Cancel")),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Карточка скина: мини-превью окна и подпись. Превью рисуется цветами
// своей палитры, а не текущей, чтобы оба варианта было видно сразу.
class _SkinCard extends StatefulWidget {
  const _SkinCard({
    required this.skin,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final AppSkin skin;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SkinCard> createState() => _SkinCardState();
}

class _SkinCardState extends State<_SkinCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = paletteOf(widget.skin);
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.purple.withValues(alpha: 0.1)
                : AppColors.background.withValues(alpha: _hover ? 0.55 : 0.4),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? AppColors.purple
                  : AppColors.border.withValues(alpha: _hover ? 0.9 : 0.6),
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Превью окна: фон, обложка, строки текста и полоса трека.
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: Container(
                  height: 86,
                  color: palette.background,
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  palette.purpleDeep,
                                  palette.purpleLight,
                                ],
                              ),
                              borderRadius: BorderRadius.circular(7),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _line(palette.ink, 0.8, 8),
                                const SizedBox(height: 5),
                                _line(palette.inkDim, 0.5, 6),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: palette.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: 0.45,
                          child: Container(
                            decoration: BoxDecoration(
                              color: palette.purple,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 10.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 17,
                    color: selected
                        ? AppColors.purple
                        : AppColors.inkDim.withValues(alpha: 0.6),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(Color color, double widthFactor, double height) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(height / 2),
        ),
      ),
    );
  }
}

// Строка пользовательского скина: палитра, имя, автор и кнопка «открыть
// папку». Клик по строке применяет скин.
class _CustomSkinTile extends StatefulWidget {
  const _CustomSkinTile({
    required this.skin,
    required this.selected,
    required this.onTap,
    required this.onOpen,
    required this.onDelete,
  });

  final CustomSkin skin;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  State<_CustomSkinTile> createState() => _CustomSkinTileState();
}

class _CustomSkinTileState extends State<_CustomSkinTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final skin = widget.skin;
    final selected = widget.selected;
    final palette = skin.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.purple.withValues(alpha: 0.1)
                : AppColors.background.withValues(alpha: _hover ? 0.55 : 0.35),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? AppColors.purple
                  : AppColors.border.withValues(alpha: _hover ? 0.9 : 0.6),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              // Мини-превью палитры скина.
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [palette.background, palette.surface],
                  ),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: palette.border),
                ),
                child: Center(
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [palette.purpleDeep, palette.purpleLight],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      skin.author.isEmpty
                          ? L10n.t("Свой скин", "Custom skin")
                          : L10n.t(
                              "Автор: ${skin.author}",
                              "By ${skin.author}",
                            ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.inkDim, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (selected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 17,
                  color: AppColors.purple,
                ),
              IconButton(
                onPressed: widget.onOpen,
                tooltip: L10n.t("Открыть папку скина", "Open skin folder"),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.folder_open_rounded,
                  size: 17,
                  color: _hover ? AppColors.purpleLight : AppColors.inkDim,
                ),
              ),
              IconButton(
                onPressed: widget.onDelete,
                tooltip: L10n.t("Удалить скин", "Delete skin"),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 17,
                  color: _hover ? AppColors.danger : AppColors.inkDim,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Кнопка действия в разделе скинов.
class _SkinAction extends StatelessWidget {
  const _SkinAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.ink,
        backgroundColor: AppColors.background.withValues(alpha: 0.45),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: AppColors.border),
        ),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      icon: Icon(icon, size: 16, color: AppColors.purpleLight),
      label: Text(label),
    );
  }
}

class _Chip extends StatefulWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [AppColors.purpleDeep, AppColors.purple],
                  )
                : null,
            color: selected
                ? null
                : AppColors.background.withValues(alpha: _hover ? 0.65 : 0.45),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: selected
                  ? Colors.transparent
                  : AppColors.border.withValues(alpha: _hover ? 0.9 : 0.7),
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: AppColors.purple.withValues(alpha: 0.28),
                      blurRadius: 14,
                    ),
                  ]
                : null,
          ),
          child: Text(
            widget.label,
            style: TextStyle(
              color: selected ? Colors.white : AppColors.inkDim,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _LanguageTile extends StatefulWidget {
  const _LanguageTile({
    required this.language,
    required this.selected,
    required this.onTap,
  });

  final AppLanguage language;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_LanguageTile> createState() => _LanguageTileState();
}

class _LanguageTileState extends State<_LanguageTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final language = widget.language;
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          color: selected
              ? AppColors.purple.withValues(alpha: 0.1)
              : (_hover
                    ? AppColors.surface.withValues(alpha: 0.5)
                    : Colors.transparent),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? AppColors.purple
                        : AppColors.border.withValues(alpha: 0.9),
                    width: 2,
                  ),
                ),
                child: selected
                    ? Center(
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppColors.purple,
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  language.title,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              Text(
                language.badge,
                style: TextStyle(
                  color: AppColors.inkDim.withValues(alpha: 0.7),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Одна полоса эквалайзера: вертикальный ползунок от -12 до +12 дБ.
class _EqBand extends StatelessWidget {
  const _EqBand({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final rounded = value.round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          rounded == 0 ? "0" : "${rounded > 0 ? "+" : ""}$rounded",
          style: TextStyle(
            color: rounded == 0 ? AppColors.inkDim : AppColors.purpleLight,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: 38,
          height: 118,
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: AppColors.purple,
                inactiveTrackColor: AppColors.border,
                thumbColor: Colors.white,
                overlayColor: AppColors.purple.withValues(alpha: 0.16),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: value,
                min: AppSettings.eqMin,
                max: AppSettings.eqMax,
                divisions: 24,
                onChanged: onChanged,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: TextStyle(
            color: AppColors.inkDim,
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }
}

class _ValuePill extends StatelessWidget {
  const _ValuePill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.purple.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.purple.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: AppColors.purpleLight,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppColors.background.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: AppColors.border.withValues(alpha: 0.8)),
          ),
          child: Icon(
            icon,
            size: 16,
            color: enabled
                ? AppColors.ink
                : AppColors.inkDim.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

// ОКНО ВЫБОРА ЦВЕТА
// Кроме ползунков R/G/B здесь есть поле для кода #RRGGBB и палитра готовых
// оттенков: на телефоне нужный цвет удобнее сразу ткнуть пальцем, а на
// компьютере — ввести точный код с клавиатуры.
class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({required this.title, required this.initial});

  final String title;
  final Color initial;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late int _red;
  late int _green;
  late int _blue;
  late final TextEditingController _hex;
  late final List<Color> _swatches = _buildSwatches();

  @override
  void initState() {
    super.initState();
    final argb = widget.initial.toARGB32();
    _red = (argb >> 16) & 0xFF;
    _green = (argb >> 8) & 0xFF;
    _blue = argb & 0xFF;
    _hex = TextEditingController(text: _hexDigits);
  }

  @override
  void dispose() {
    _hex.dispose();
    super.dispose();
  }

  Color get _color => Color.fromARGB(255, _red, _green, _blue);

  String get _hexDigits => (_color.toARGB32() & 0xFFFFFF)
      .toRadixString(16)
      .padLeft(6, "0")
      .toUpperCase();

  // Обновляем цвет и подпись кода, не трогая поле, пока пользователь
  // набирает его сам: иначе курсор прыгал бы в конец после каждой цифры.
  void _syncHex({bool force = false}) {
    final text = _hexDigits;
    if (!force && _hex.text.toUpperCase() == text) return;
    _hex.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _setColor(Color color) {
    final argb = color.toARGB32();
    setState(() {
      _red = (argb >> 16) & 0xFF;
      _green = (argb >> 8) & 0xFF;
      _blue = argb & 0xFF;
    });
    _syncHex();
  }

  void _setChannel({int? red, int? green, int? blue}) {
    setState(() {
      _red = red ?? _red;
      _green = green ?? _green;
      _blue = blue ?? _blue;
    });
    _syncHex();
  }

  void _onHexChanged(String value) {
    final parsed = _parseHex(value);
    if (parsed == null) return;
    final argb = parsed.toARGB32();
    setState(() {
      _red = (argb >> 16) & 0xFF;
      _green = (argb >> 8) & 0xFF;
      _blue = argb & 0xFF;
    });
  }

  // Enter или уход из поля: приводим запись к виду из шести цифр. Если код
  // так и не стал корректным, возвращаем последний выбранный цвет.
  void _normalizeHex() {
    _syncHex(force: true);
  }

  void _selectSwatch(Color color) => _setColor(color);

  static List<Color> _buildSwatches() {
    final colors = <Color>[];
    // Первый ряд — от чёрного к белому: нейтральные цвета нужны чаще всего.
    for (var i = 0; i < 9; i++) {
      final value = (i * 255 / 8).round();
      colors.add(Color.fromARGB(255, value, value, value));
    }
    // Остальные ряды — девять оттенков по кругу в разной насыщенности:
    // от ярких и глубоких до пастельных и тёмных.
    const shades = <List<double>>[
      [0.9, 1.0],
      [1.0, 0.62],
      [0.5, 1.0],
      [0.24, 1.0],
      [1.0, 0.38],
    ];
    for (final shade in shades) {
      for (var i = 0; i < 9; i++) {
        colors.add(
          HSVColor.fromAHSV(1, i * 40.0, shade[0], shade[1]).toColor(),
        );
      }
    }
    return colors;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      title: Row(
        children: [
          Icon(Icons.palette_outlined, size: 20, color: AppColors.purple),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              widget.title,
              style: TextStyle(color: AppColors.ink, fontSize: 17),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 330,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      color: _color,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "#$_hexDigits",
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _rgbLabel(_color),
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                L10n.t("Палитра", "Palette"),
                style: TextStyle(
                  color: AppColors.inkDim,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 7),
              _palette(),
              const SizedBox(height: 14),
              TextField(
                controller: _hex,
                onChanged: _onHexChanged,
                onSubmitted: (_) => _normalizeHex(),
                onTapOutside: (_) {
                  _normalizeHex();
                  FocusScope.of(context).unfocus();
                },
                textCapitalization: TextCapitalization.characters,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r"[0-9a-fA-F]")),
                  LengthLimitingTextInputFormatter(6),
                ],
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: L10n.t("Код цвета", "Color code"),
                  labelStyle: TextStyle(color: AppColors.inkDim, fontSize: 12),
                  prefixText: "#",
                  hintText: "7A4DFF",
                  hintStyle: TextStyle(
                    color: AppColors.inkDim.withValues(alpha: 0.55),
                    fontSize: 13,
                  ),
                  filled: true,
                  fillColor: AppColors.background.withValues(alpha: 0.6),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: AppColors.border),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: AppColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: AppColors.purple),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              _slider("R", _red, (value) => _setChannel(red: value)),
              _slider("G", _green, (value) => _setChannel(green: value)),
              _slider("B", _blue, (value) => _setChannel(blue: value)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(foregroundColor: AppColors.inkDim),
          child: Text(L10n.t("Отмена", "Cancel")),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_color),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.purple,
            foregroundColor: Colors.white,
          ),
          child: Text(L10n.t("Готово", "Done")),
        ),
      ],
    );
  }

  Widget _palette() {
    return LayoutBuilder(
      builder: (context, constraints) {
        const columns = 9;
        const gap = 6.0;
        final raw = (constraints.maxWidth - gap * (columns - 1)) / columns;
        final size = raw.clamp(18.0, 32.0);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final color in _swatches) _swatch(color, size)],
        );
      },
    );
  }

  Widget _swatch(Color color, double size) {
    final selected = color.toARGB32() == _color.toARGB32();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _selectSwatch(color),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected
                ? AppColors.purpleLight
                : Colors.white.withValues(alpha: 0.16),
            width: selected ? 2.5 : 1,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: AppColors.purple.withValues(alpha: 0.55),
                    blurRadius: 7,
                  ),
                ]
              : null,
        ),
      ),
    );
  }

  Widget _slider(String label, int value, ValueChanged<int> onChanged) {
    return Row(
      children: [
        SizedBox(
          width: 16,
          child: Text(
            label,
            style: TextStyle(
              color: AppColors.ink,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            divisions: 255,
            activeColor: AppColors.purple,
            inactiveColor: AppColors.border,
            label: "$value",
            onChanged: (next) => onChanged(next.round()),
          ),
        ),
        SizedBox(
          width: 32,
          child: Text(
            "$value",
            textAlign: TextAlign.right,
            style: TextStyle(color: AppColors.inkDim, fontSize: 11.5),
          ),
        ),
      ],
    );
  }
}

// Разбираем код цвета в форматах RRGGBB, #RRGGBB и коротком RGB.
Color? _parseHex(String raw) {
  var text = raw.trim().replaceAll("#", "");
  if (text.length == 3) {
    text = text.split("").map((char) => "$char$char").join();
  }
  if (text.length != 6) return null;
  final value = int.tryParse(text, radix: 16);
  if (value == null) return null;
  return Color.fromARGB(
    255,
    (value >> 16) & 0xFF,
    (value >> 8) & 0xFF,
    value & 0xFF,
  );
}

// Выбор одного цвета: образец, название и RGB-подпись. Клик открывает
// палитру, поле кода и ползунки R/G/B.
class _ColorChoice extends StatefulWidget {
  const _ColorChoice({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_ColorChoice> createState() => _ColorChoiceState();
}

class _ColorChoiceState extends State<_ColorChoice> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: AppColors.background.withValues(alpha: _hover ? 0.55 : 0.4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _hover
                  ? AppColors.purple.withValues(alpha: 0.7)
                  : AppColors.border.withValues(alpha: 0.7),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: AppColors.border),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "${_hexColor(widget.color)} · ${_rgbLabel(widget.color)}",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.inkDim, fontSize: 10),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.tune_rounded,
                size: 16,
                color: _hover ? AppColors.purpleLight : AppColors.inkDim,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _hexColor(Color color) {
  final rgb = color.toARGB32() & 0xFFFFFF;
  return "#${rgb.toRadixString(16).padLeft(6, "0").toUpperCase()}";
}

String _rgbLabel(Color color) {
  final argb = color.toARGB32();
  return "R ${(argb >> 16) & 0xFF} G ${(argb >> 8) & 0xFF} B ${argb & 0xFF}";
}
