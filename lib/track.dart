import 'package:flutter/foundation.dart';

import 'l10n.dart';

// ОТКУДА БЕРЁТСЯ ЗВУК
// asset — встроенные примеры из папки assets;
// file  — обычный файл на диске (настольные версии и мобильные);
// blob  — файл, выбранный в браузере и сохранённый в IndexedDB.
enum TrackOrigin { asset, file, blob }

// МОДЕЛЬ ТРЕКА
// Название и исполнитель выводятся из имени файла («Artist - Title.mp3»),
// а адрес (asset-имя, путь или blob-ссылка) зависит от платформы.
@immutable
class Track {
  const Track({
    required this.id,
    required this.title,
    required this.artist,
    required this.origin,
    required this.location,
    this.fileName,
    this.duration,
    this.cover,
    this.artwork,
    this.customCover = false,
  });

  // Устойчивый идентификатор: по нему живут избранное и плейлисты.
  final String id;
  final String title;
  final String artist;
  final TrackOrigin origin;

  // AssetSource / DeviceFileSource / UrlSource — см. PlaybackController.
  final String location;

  // Имя файла без пути: нужно для переноса музыки в другую папку,
  // когда путь (а значит, и id) меняется.
  final String? fileName;

  // Длительность из тегов файла. Может быть неизвестна — тогда в списке
  // таймер просто не показываем.
  final Duration? duration;

  // Обложка: ключ asset:/file:/data: (см. library/cover_store.dart).
  // null — у трека ещё нет обложки, плеер подставит встроенную.
  final String? cover;

  // Обложка, встроенная в сам файл (ID3 APIC, FLAC PICTURE, MP4 covr).
  // Показывается, если пользователь не выбрал свою картинку.
  final Uint8List? artwork;

  // Пользователь явно выбрал обложку (фото или встроенную в Verve). Тогда
  // она важнее картинки из файла. Вычисляется библиотекой по сохранённым
  // настройкам, поэтому переживает перезапуск.
  final bool customCover;

  bool get isBuiltIn => origin == TrackOrigin.asset;

  Track copyWith({
    String? title,
    String? artist,
    Duration? duration,
    String? cover,
    Uint8List? artwork,
    bool? customCover,
  }) {
    return Track(
      id: id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      origin: origin,
      location: location,
      fileName: fileName,
      duration: duration ?? this.duration,
      cover: cover ?? this.cover,
      artwork: artwork ?? this.artwork,
      customCover: customCover ?? this.customCover,
    );
  }

  // Встроенные примеры: остаются в библиотеке, даже когда папка пуста.
  static const List<Track> builtIn = <Track>[
    Track(
      id: "asset:dreams.mp3",
      title: "Dreams",
      artist: "Beck",
      origin: TrackOrigin.asset,
      location: "dreams.mp3",
      fileName: "dreams.mp3",
      duration: Duration(minutes: 5, seconds: 14),
    ),
    Track(
      id: "asset:colors.mp3",
      title: "Colors",
      artist: "Beck",
      origin: TrackOrigin.asset,
      location: "colors.mp3",
      fileName: "colors.mp3",
      duration: Duration(minutes: 4, seconds: 22),
    ),
    Track(
      id: "asset:proklyatie_faraona.mp3",
      title: "Проклятие фараона",
      artist: "Chechil",
      origin: TrackOrigin.asset,
      location: "proklyatie_faraona.mp3",
      fileName: "proklyatie_faraona.mp3",
      duration: Duration(minutes: 1, seconds: 56),
    ),
    Track(
      id: "asset:one_way_or_another.mp3",
      title: "One Way or Another",
      artist: "The Faim",
      origin: TrackOrigin.asset,
      location: "one_way_or_another.mp3",
      fileName: "one_way_or_another.mp3",
      duration: Duration(minutes: 2, seconds: 18),
    ),
  ];

  // Заглушка, когда в очереди нет ни одного трека. Не const: подпись
  // зависит от языка интерфейса.
  static Track get empty => Track(
    id: "empty",
    title: L10n.t("Ничего не играет", "Nothing is playing"),
    artist: L10n.t("Добавьте музыку в библиотеку", "Add music to your library"),
    origin: TrackOrigin.asset,
    location: "",
  );
  // «01. Artist - Title.mp3» → исполнитель и название.
  // Теги файла важнее имени: если они есть, берём их.
  factory Track.fromFileName({
    required String id,
    required String fileName,
    required TrackOrigin origin,
    required String location,
    String? title,
    String? artist,
    Duration? duration,
    Uint8List? artwork,
  }) {
    var base = fileName;
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    // Номер трека в начале имени только мешает.
    base = base.replaceFirst(RegExp(r'^\s*\d{1,3}\s*[.)\-_]\s*'), '').trim();

    String? parsedTitle;
    String? parsedArtist;
    final dash = base.indexOf(' - ');
    if (dash > 0 && dash < base.length - 3) {
      final left = base.substring(0, dash).trim();
      final right = base.substring(dash + 3).trim();
      if (left.isNotEmpty && right.isNotEmpty) {
        parsedArtist = left;
        parsedTitle = right;
      }
    }
    return Track(
      id: id,
      title: _firstFilled(title, parsedTitle, base.isEmpty ? fileName : base),
      artist: _firstFilled(
        artist,
        parsedArtist,
        L10n.t("Неизвестный исполнитель", "Unknown artist"),
      ),
      origin: origin,
      location: location,
      fileName: fileName,
      duration: duration,
      artwork: artwork,
    );
  }

  static String _firstFilled(String? a, String? b, String fallback) {
    if (a != null && a.trim().isNotEmpty) return a.trim();
    if (b != null && b.trim().isNotEmpty) return b.trim();
    return fallback;
  }

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => "Track($id, $artist — $title)";
}

// «3:07», а для длинных записей «1:02:07» — как в обычных плеерах.
String formatDuration(Duration duration) {
  final total = duration.inSeconds;
  final seconds = (total % 60).toString().padLeft(2, "0");
  final minutes = (total ~/ 60) % 60;
  final hours = total ~/ 3600;
  if (hours > 0) {
    return "$hours:${minutes.toString().padLeft(2, "0")}:$seconds";
  }
  return "$minutes:$seconds";
}
