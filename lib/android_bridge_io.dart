// Мост к Android. Канал поднимает MainActivity: он же спрашивает
// разрешение на музыку и держит системный эквалайзер.
import 'dart:io';

import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('verve/audio_fx');

bool get isAndroidPlatform => Platform.isAndroid;

// Разрешение на чтение музыки. На Android 13+ это READ_MEDIA_AUDIO,
// на более старых — READ_EXTERNAL_STORAGE. Возвращает true, если доступ есть.
Future<bool> ensureMediaAccess() async {
  if (!Platform.isAndroid) return false;
  try {
    final granted = await _channel.invokeMethod<bool>('ensureMediaAccess');
    return granted ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

// Пять полос из настроек в децибелах. Нативный код сам раскладывает их
// по полосам конкретного телефона.
Future<void> applyEqualizer(List<double> bands) async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>('setEqualizerBands', {
      'bands': bands,
    });
  } on PlatformException {
    // Эквалайзер может быть недоступен на конкретном устройстве.
  } on MissingPluginException {
    // Канал не поднят (например, тесты) — просто не применяем.
  }
}

Future<void> releaseEqualizer() async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>('releaseEqualizer');
  } on PlatformException {
    // Уже освобождён.
  } on MissingPluginException {
    // Канал не поднят.
  }
}
