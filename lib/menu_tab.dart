import 'package:flutter/material.dart';

import 'l10n.dart';

// Вкладки главного меню. Пока это только оболочка: у каждой есть название,
// подпись и иконка, содержимое появится позже.
enum MenuTab { search, favorites, library, profile, settings }

extension MenuTabInfo on MenuTab {
  String get title => switch (this) {
    MenuTab.search => L10n.t("Поиск", "Search"),
    MenuTab.favorites => L10n.t("Избранное", "Favorites"),
    MenuTab.library => L10n.t("Библиотека", "Library"),
    MenuTab.profile => L10n.t("Профиль", "Profile"),
    MenuTab.settings => L10n.t("Настройки", "Settings"),
  };

  String get hint => switch (this) {
    MenuTab.search => L10n.t(
      "Найдём подкаст по названию, автору или теме",
      "Find music by title, artist or topic",
    ),
    MenuTab.favorites => L10n.t(
      "Выпуски, которые вы сохранили",
      "Tracks you saved",
    ),
    MenuTab.library => L10n.t(
      "Подписки, история и загрузки",
      "Your music, playlists and folders",
    ),
    MenuTab.profile => L10n.t(
      "Настройки, аккаунт и статистика",
      "Your local collection and storage",
    ),
    MenuTab.settings => L10n.t(
      "Клавиши, язык, таймер сна и звук",
      "Keys, language, sleep timer and sound",
    ),
  };

  IconData get icon => switch (this) {
    MenuTab.search => Icons.search_rounded,
    MenuTab.favorites => Icons.favorite_border_rounded,
    MenuTab.library => Icons.library_music_outlined,
    MenuTab.profile => Icons.person_outline_rounded,
    MenuTab.settings => Icons.settings_outlined,
  };

  IconData get activeIcon => switch (this) {
    MenuTab.search => Icons.search_rounded,
    MenuTab.favorites => Icons.favorite_rounded,
    MenuTab.library => Icons.library_music_rounded,
    MenuTab.profile => Icons.person_rounded,
    MenuTab.settings => Icons.settings_rounded,
  };
}
