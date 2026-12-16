import 'audio_engine_base.dart';

// Веб и всё, что не попало под dart:io, остаётся на audioplayers.
void ensureAudioEngineInitialized() {}

AudioEngine createAudioEngine() => AudioplayersEngine();
