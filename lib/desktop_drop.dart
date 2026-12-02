// Перетаскивание файлов из проводника в окно приложения.
// На Windows работает через системное сообщение WM_DROPFILES (см.
// windows/runner/flutter_window.cpp), на остальных платформах — заглушка.
export 'desktop_drop_stub.dart' if (dart.library.io) 'desktop_drop_io.dart';
