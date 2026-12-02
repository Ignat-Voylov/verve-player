import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// НАТИВНОЕ ПЕРЕТАСКИВАНИЕ ФАЙЛОВ
// Windows-раннер принимает WM_DROPFILES и присылает сюда список путей.
// Канал общий на всё приложение: бросить музыку можно в любом месте окна,
// а не только на вкладке «Библиотека».
const MethodChannel _channel = MethodChannel('verve/files');

typedef DroppedPathsCallback = void Function(List<String> paths);

DroppedPathsCallback? _callback;

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

Future<void> attachDesktopDrop(DroppedPathsCallback onDrop) async {
  if (!_supported) return;
  _callback = onDrop;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'dropped') return;
    final arguments = call.arguments;
    if (arguments is! List) return;
    final paths = <String>[
      for (final item in arguments)
        if (item is String && item.isNotEmpty) item,
    ];
    if (paths.isNotEmpty) _callback?.call(paths);
  });
}

void detachDesktopDrop() {
  if (!_supported) return;
  _callback = null;
  _channel.setMethodCallHandler(null);
}
