import 'package:flutter/foundation.dart';

// Заглушка для платформ с обычной системной рамкой: своя полоса заголовка
// там не нужна, все команды ничего не делают.
final ValueNotifier<bool> windowMaximized = ValueNotifier<bool>(false);

bool get windowControlsSupported => false;

Future<void> initWindowControls() async {}

Future<void> minimizeWindow() async {}

Future<void> toggleMaximizeWindow() async {}

Future<void> closeWindow() async {}

void startWindowDrag() {}
