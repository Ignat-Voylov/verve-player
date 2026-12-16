// Мост к Android. Канал поднимает MainActivity: он же спрашивает
// разрешение на музыку, держит системный эквалайзер и медиасессию.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('verve/audio_fx');

bool get isAndroidPlatform => Platform.isAndroid;
bool get isMobilePlatform => Platform.isAndroid || Platform.isIOS;
bool get isWindowsPlatform => Platform.isWindows;

// Событие «открыть плеер» приходит из уведомления или с экрана блокировки.
final StreamController<void> _openPlayer = StreamController<void>.broadcast();
Stream<void> get androidOpenPlayerEvents => _openPlayer.stream;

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
    await _channel.invokeMethod<void>('setEqualizerBands', {'bands': bands});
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

// Отправляет текущий трек в системную медиасессию: уведомление, экран
// блокировки, наушники и часы читают именно её. Обложка передаётся байтами
// только при смене трека, чтобы не гонять большие массивы каждую секунду.
Future<void> updateAndroidMediaSession({
  required String title,
  required String artist,
  required bool playing,
  required int positionMs,
  required int durationMs,
  required String repeatMode,
  required bool shuffle,
  String? repeatLabel,
  String? shuffleLabel,
  Uint8List? artwork,
}) async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>('updateMediaSession', {
      'title': title,
      'artist': artist,
      'playing': playing,
      'positionMs': positionMs,
      'durationMs': durationMs,
      'repeatMode': repeatMode,
      'shuffle': shuffle,
      'repeatLabel': ?repeatLabel,
      'shuffleLabel': ?shuffleLabel,
      'artwork': ?artwork,
    });
  } on PlatformException {
    // Медиасессия недоступна — плеер продолжает работать без уведомления.
  } on MissingPluginException {
    // Канал не поднят (например, тесты).
  }
}

Future<void> clearAndroidMediaSession() async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>('clearMediaSession');
  } on PlatformException {
    // Уже очищено.
  } on MissingPluginException {
    // Канал не поднят.
  }
}

// Свернуть приложение (кнопка «Назад» на телефоне): музыка продолжает
// играть, задача остаётся в недавних приложениях.
Future<void> moveTaskToBack() async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>('moveTaskToBack');
  } on PlatformException {
    // Не удалось — ничего страшного.
  } on MissingPluginException {
    // Канал не поднят.
  }
}

// Приложение запустили нажатием на уведомление. Запрос нужен только при
// холодном старте: при уже открытом приложении событие приходит потоком.
Future<bool> consumeAndroidOpenPlayerRequest() async {
  if (!Platform.isAndroid) return false;
  try {
    return await _channel.invokeMethod<bool>('consumeOpenPlayer') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

// Команды из уведомления, экрана блокировки и наушников. Нативный код
// зовёт их через тот же канал; здесь они превращаются в вызовы плеера.
void installAndroidMediaCommands({
  required void Function() onPlay,
  required void Function() onPause,
  required void Function() onNext,
  required void Function() onPrevious,
  required void Function(int positionMs) onSeekTo,
  required void Function() onRepeat,
  required void Function() onShuffle,
}) {
  if (!Platform.isAndroid) return;
  _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'mediaPlay':
        onPlay();
        break;
      case 'mediaPause':
        onPause();
        break;
      case 'mediaNext':
        onNext();
        break;
      case 'mediaPrevious':
        onPrevious();
        break;
      case 'mediaSeekTo':
        final value = call.arguments;
        if (value is int) onSeekTo(value);
        break;
      case 'mediaRepeat':
        onRepeat();
        break;
      case 'mediaShuffle':
        onShuffle();
        break;
      case 'openPlayer':
        _openPlayer.add(null);
        break;
    }
    return null;
  });
}
