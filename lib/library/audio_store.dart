// Выбор реализации хранилища под текущую платформу.
export 'audio_store_base.dart';
export 'audio_store_stub.dart'
    if (dart.library.io) 'audio_store_io.dart'
    if (dart.library.js_interop) 'audio_store_web.dart';
