import 'dart:io';

import 'package:media_kit/media_kit.dart';

import 'audio_engine_base.dart';
import 'audio_engine_windows.dart';

// На Windows звук идёт через media_kit: у libmpv есть фильтр equalizer,
// поэтому полосы эквалайзера слышно, а не только сохраняются в настройках.
// Остальные системы продолжают работать на audioplayers.
void ensureAudioEngineInitialized() {
  if (Platform.isWindows) MediaKit.ensureInitialized();
}

AudioEngine createAudioEngine() {
  if (Platform.isWindows) return MediaKitEngine();
  return AudioplayersEngine();
}
