// Заглушка для платформ без MediaSession (Android, iOS, Windows, Linux).
// На вебе вместо неё подключается media_keys_web.dart.

void installMediaKeys({
  required void Function() onPlay,
  required void Function() onPause,
  required void Function() onNext,
  required void Function() onPrevious,
}) {}

void setMediaPlaybackState(bool playing) {}

void setMediaMetadata({
  required String title,
  required String artist,
  String? artwork,
}) {}
