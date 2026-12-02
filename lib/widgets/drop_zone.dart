// Перетаскивание файлов в окно. В браузере работает через события
// документа, на остальных платформах просто пропускает содержимое.
export 'drop_zone_stub.dart' if (dart.library.js_interop) 'drop_zone_web.dart';
