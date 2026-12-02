import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// УПРАВЛЕНИЕ ОКНОМ
// Windows-раннер убирает системный заголовок и слушает команды из этого
// канала. Состояние «развёрнуто» приходит обратно отдельным вызовом, чтобы
// иконка на кнопке всегда совпадала с реальным окном.
const MethodChannel _channel = MethodChannel('verve/window');

// Развёрнуто ли окно сейчас. Слушаем из виджета кнопки.
final ValueNotifier<bool> windowMaximized = ValueNotifier<bool>(false);

bool get windowControlsSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

bool _initialized = false;

Future<void> initWindowControls() async {
  if (!windowControlsSupported || _initialized) return;
  _initialized = true;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'maximized') return;
    final value = call.arguments;
    if (value is bool) windowMaximized.value = value;
  });
  try {
    final maximized = await _channel.invokeMethod<bool>('isMaximized');
    if (maximized != null) windowMaximized.value = maximized;
  } catch (_) {
    // Канал ещё не готов — кнопка просто начнёт с иконки «развернуть».
  }
}

Future<void> minimizeWindow() async {
  if (!windowControlsSupported) return;
  try {
    await _channel.invokeMethod<void>('minimize');
  } catch (_) {
    // Окно уже закрывается — команду можно проигнорировать.
  }
}

Future<void> toggleMaximizeWindow() async {
  if (!windowControlsSupported) return;
  try {
    await _channel.invokeMethod<void>('toggleMaximize');
  } catch (_) {
    // Ничего страшного: состояние обновится следующим WM_SIZE.
  }
}

Future<void> closeWindow() async {
  if (!windowControlsSupported) return;
  try {
    await _channel.invokeMethod<void>('close');
  } catch (_) {
    // Приложение уже завершается.
  }
}

// Начало перетаскивания окна за заголовок. Нативная сторона отпускает
// захват мыши у Flutter и запускает системный цикл перемещения.
void startWindowDrag() {
  if (!windowControlsSupported) return;
  unawaited(_channel.invokeMethod<void>('drag').catchError((_) {}));
}
