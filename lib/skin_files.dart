// ИМЕНА ФАЙЛОВ СКИНА
// Набор картинок фиксированный, как в osu!: пользователь кладёт файлы с
// этими именами в папку скина, а приложение подставляет их вместо встроенных.
// Если файла нет — берётся встроенный, поэтому скин может быть частичным.
const Map<String, String> bundledSkinAssets = {
  // Иконки боковой панели.
  "search.png": "assets/skin/search.png",
  "search_active.png": "assets/skin/search_active.png",
  "favorites.png": "assets/skin/favorites.png",
  "favorites_active.png": "assets/skin/favorites_active.png",
  "library.png": "assets/skin/library.png",
  "library_active.png": "assets/skin/library_active.png",
  "profile.png": "assets/skin/profile.png",
  "profile_active.png": "assets/skin/profile_active.png",
  "settings.png": "assets/skin/settings.png",
  "settings_active.png": "assets/skin/settings_active.png",

  // Громкость: полный, средний и выключенный звук.
  "volume_high.png": "assets/skin/volume_high.png",
  "volume_low.png": "assets/skin/volume_low.png",
  "volume_off.png": "assets/skin/volume_off.png",

  // Кнопки мини-плеера.
  "previous_mini.png": "assets/previous_mini.png",
  "play_mini.png": "assets/play_mini.png",
  "pause_mini.png": "assets/pause_mini.png",
  "next_mini.png": "assets/next_mini.png",

  // Полоса перемотки: пустая, заполненная и бегунок.
  "empty_track.png": "assets/empty_track.png",
  "filled_track.png": "assets/filled_track.png",
  "thumb.png": "assets/thumb.png",

  // Логотип на заставке приложения (Windows без видео).
  "Verve.gif": "assets/Verve.gif",

  // Спрайт-листы больших кнопок (одна строка кадров 201 px высотой).
  "previous.png": "assets/anim/previous.png",
  "next.png": "assets/anim/next.png",
  "to_playing.png": "assets/anim/to_playing.png",
  "to_paused.png": "assets/anim/to_paused.png",
};

// Список всех файлов, которые скин может переопределить.
List<String> get skinFileNames =>
    bundledSkinAssets.keys.toList(growable: false);
