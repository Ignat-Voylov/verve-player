// Заглушка для платформ без Android: доступ к музыке, эквалайзер,
// медиасессия и сворачивание окна обрабатываются на стороне Android,
// здесь всё превращается в no-op.
import 'dart:async';
import 'dart:typed_data';

bool get isAndroidPlatform => false;
bool get isMobilePlatform => false;
bool get isWindowsPlatform => false;

Stream<void> get androidOpenPlayerEvents => const Stream<void>.empty();

Future<bool> ensureMediaAccess() async => false;

Future<void> applyEqualizer(List<double> bands) async {}

Future<void> releaseEqualizer() async {}

Future<void> updateAndroidMediaSession({
  required String title,
  required String artist,
  required bool playing,
  required int positionMs,
  required int durationMs,
  required String repeatMode,
  required bool shuffle,
  String? repeatLabel,
  String? shuffleLabel,
  Uint8List? artwork,
}) async {}

Future<void> clearAndroidMediaSession() async {}

Future<void> moveTaskToBack() async {}

Future<bool> consumeAndroidOpenPlayerRequest() async => false;

void installAndroidMediaCommands({
  required void Function() onPlay,
  required void Function() onPause,
  required void Function() onNext,
  required void Function() onPrevious,
  required void Function(int positionMs) onSeekTo,
  required void Function() onRepeat,
  required void Function() onShuffle,
}) {}
