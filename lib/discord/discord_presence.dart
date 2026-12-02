import 'dart:async';

import 'package:flutter/foundation.dart';

import 'discord_transport.dart';
import 'transport_stub.dart'
    if (dart.library.io) 'transport_windows.dart'
    as platform;

// СОСТОЯНИЕ DISCORD RICH PRESENCE
// off          — выключено в настройках;
// needId       — включено, но не указан Application ID;
// connecting   — канал открыт, ждём ответа READY;
// connected    — активность обновляется;
// discordClosed— Discord не запущен (или закрылся) — пробуем позже;
// invalidId    — Discord отверг Application ID, повторов не будет;
// unsupported  — платформа без локального канала Discord.
enum DiscordStatus {
  off,
  needId,
  connecting,
  connected,
  discordClosed,
  invalidId,
  unsupported,
}

// DISCORD RICH PRESENCE
// Держит одно соединение с Discord и отправляет туда текущий трек.
// Настройки приходят из AppSettings, поэтому включение и Application ID
// можно менять без пересборки приложения.
class DiscordPresence {
  DiscordPresence._();

  static final DiscordPresence instance = DiscordPresence._();

  static const Duration _pollInterval = Duration(milliseconds: 400);
  static const Duration _retryDelay = Duration(seconds: 12);

  // Экран настроек слушает это значение, чтобы показать статус подключения.
  final ValueNotifier<DiscordStatus> status = ValueNotifier(DiscordStatus.off);

  DiscordTransport? _transport;
  Timer? _pollTimer;
  Timer? _retryTimer;
  bool _enabled = false;
  String _clientId = '';
  bool _ready = false;
  bool _gaveUp = false;
  Map<String, Object?> _activity = const {};
  String _identity = '';
  Duration _lastPosition = Duration.zero;
  int _nonce = 0;

  bool get enabled => _enabled;

  // Вызывается при изменении настроек: включает/выключает активность и
  // переподключается, если поменялся Application ID.
  void configure({required bool enabled, required String clientId}) {
    final id = clientId.trim();
    final same = enabled == _enabled && id == _clientId;
    if (same) {
      // Настройки не менялись, но соединения нет — например, Discord
      // запустили позже. Пробуем подключиться ещё раз.
      if (enabled &&
          id.isNotEmpty &&
          !_gaveUp &&
          _transport == null &&
          _retryTimer == null) {
        _connect();
      }
      return;
    }
    _enabled = enabled;
    _clientId = id;
    _gaveUp = false;
    _identity = '';
    _teardown();
    if (!enabled) {
      status.value = DiscordStatus.off;
      return;
    }
    if (!platform.discordTransportSupported) {
      status.value = DiscordStatus.unsupported;
      return;
    }
    if (id.isEmpty) {
      status.value = DiscordStatus.needId;
      return;
    }
    _connect();
  }

  // Обновляет активность. Повторные вызовы с тем же треком и состоянием
  // ничего не отправляют: контроллер плеера уведомляет каждую секунду.
  void setNowPlaying({
    String? title,
    String? artist,
    required bool playing,
    Duration position = Duration.zero,
  }) {
    if (!_enabled) return;
    final cleanTitle = _clean(title);
    final cleanArtist = _clean(artist);
    final identity = '${cleanTitle ?? ''}|${cleanArtist ?? ''}|$playing';
    final seeked =
        (position - _lastPosition).abs() > const Duration(seconds: 2);
    _lastPosition = position;
    if (identity == _identity && !seeked) return;
    _identity = identity;
    if (cleanTitle == null) {
      _activity = const {};
    } else {
      _activity = {
        'type': 2,
        'status_display_type': 1,
        'details': cleanTitle,
        'state': ?cleanArtist,
        if (playing)
          'timestamps': {
            'start': DateTime.now().subtract(position).millisecondsSinceEpoch,
          },
        'buttons': [
          {
            'label': 'Скачать Verve player',
            'url': 'https://github.com/Ignat-Voylov/verve-player/releases/tag/V0.5.0',
          },
        ],
      };
    }
    _push();
  }

  // Убирает подробности, показывая только название приложения.
  void setIdle({required String details, required String state}) {
    if (!_enabled) return;
    final identity = 'idle|$details|$state';
    if (identity == _identity) return;
    _identity = identity;
    _activity = {'details': details, 'state': state};
    _push();
  }

  void dispose() {
    _enabled = false;
    _teardown();
    status.value = DiscordStatus.off;
  }

  void _connect() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!_enabled || _clientId.isEmpty) return;
    _teardown();
    try {
      final transport = platform.createDiscordTransport();
      if (transport == null) {
        status.value = DiscordStatus.unsupported;
        return;
      }
      transport.open();
      _transport = transport;
      _ready = false;
      status.value = DiscordStatus.connecting;
      transport.send(0, {'v': 1, 'client_id': _clientId});
      _pollTimer = Timer.periodic(_pollInterval, (_) => _poll());
    } catch (_) {
      _teardown();
      status.value = DiscordStatus.discordClosed;
      _scheduleRetry();
    }
  }

  void _poll() {
    final transport = _transport;
    if (transport == null) return;
    List<DiscordFrame> frames;
    try {
      frames = transport.poll();
    } catch (_) {
      _lost();
      return;
    }
    for (final frame in frames) {
      switch (frame.opcode) {
        case 3: // ping — отвечаем pong
          try {
            transport.send(4, frame.payload);
          } catch (_) {
            _lost();
            return;
          }
        case 2: // Discord закрыл канал
          _lost();
          return;
        case 1: // обычный кадр
          final event = frame.payload['evt'];
          if (event == 'READY') {
            _ready = true;
            _identity = '';
            status.value = DiscordStatus.connected;
            _push();
          } else if (event == 'ERROR') {
            // Неверный Application ID: повторять бессмысленно.
            _gaveUp = true;
            _teardown();
            status.value = DiscordStatus.invalidId;
            return;
          }
      }
    }
    if (!transport.isOpen) _lost();
  }

  void _push() {
    final transport = _transport;
    if (!_ready || transport == null) return;
    try {
      transport.send(1, {
        'cmd': 'SET_ACTIVITY',
        'args': {
          'pid': platform.discordProcessId(),
          'activity': _activity.isEmpty ? null : _activity,
        },
        'nonce':
            '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}'
            '${_nonce++}',
      });
    } catch (_) {
      _lost();
    }
  }

  void _lost() {
    _teardown();
    if (!_enabled || _gaveUp) return;
    status.value = DiscordStatus.discordClosed;
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_enabled || _clientId.isEmpty || _gaveUp) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryDelay, _connect);
  }

  void _teardown() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _transport?.close();
    _transport = null;
    _ready = false;
  }

  // Discord ограничивает поля 2..128 символами.
  String? _clean(String? value) {
    final text = value?.trim();
    if (text == null || text.isEmpty) return null;
    if (text.length == 1) return '$text ';
    if (text.length > 128) return text.substring(0, 128);
    return text;
  }
}
