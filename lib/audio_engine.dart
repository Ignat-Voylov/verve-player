import 'audio_engine_base.dart';
import 'audio_engine_platform.dart'
    if (dart.library.io) 'audio_engine_io.dart'
    as impl;

// Общая точка входа к аудиодвижку. Контроллер плеера знает только этот
// интерфейс, поэтому Windows может играть через media_kit, а телефон —
// через audioplayers без ветвлений в логике.
export 'audio_engine_base.dart';

// Должно вызываться до создания первого плеера. На Windows поднимает
// библиотеку libmpv, на остальных платформах ничего не делает.
void ensureAudioEngineInitialized() => impl.ensureAudioEngineInitialized();

AudioEngine createAudioEngine() => impl.createAudioEngine();
