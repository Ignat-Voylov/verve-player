import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('navigator.mediaSession')
external JSObject? get _mediaSession;

// Браузер отдаёт системные кнопки (AirPods, клавиши клавиатуры) в MediaSession.
// Без зарегистрированных обработчиков двойное нажатие «следующий трек»
// и тройное «предыдущий» просто игнорируются.
void installMediaKeys({
  required void Function() onPlay,
  required void Function() onPause,
  required void Function() onNext,
  required void Function() onPrevious,
}) {
  final session = _mediaSession;
  if (session == null) return;

  void handle(String action, void Function() callback) {
    try {
      session.callMethod(
        'setActionHandler'.toJS,
        action.toJS,
        // Ноль параметров: браузер передаёт объект с деталями, но нам он
        // не нужен, а лишний аргумент в типизированной функции — ошибка.
        (() => callback()).toJS,
      );
    } catch (_) {
      // Браузер не поддерживает это действие — пропускаем.
    }
  }

  handle('play', onPlay);
  handle('pause', onPause);
  handle('stop', onPause);
  handle('nexttrack', onNext);
  handle('previoustrack', onPrevious);
}

// Сообщаем системе, играет трек или стоит на паузе: от этого зависит
// иконка в системном попапе и поведение медиаклавиш.
void setMediaPlaybackState(bool playing) {
  final session = _mediaSession;
  if (session == null) return;
  try {
    session.setProperty(
      'playbackState'.toJS,
      (playing ? 'playing' : 'paused').toJS,
    );
  } catch (_) {
    // Свойство необязательное.
  }
}

void setMediaMetadata({
  required String title,
  required String artist,
  String? artwork,
}) {
  final session = _mediaSession;
  if (session == null) return;
  try {
    // artwork: null браузер не принимает, поэтому свойство добавляем
    // только когда обложка реально есть.
    final init = JSObject()
      ..setProperty('title'.toJS, title.toJS)
      ..setProperty('artist'.toJS, artist.toJS);
    if (artwork != null) {
      init.setProperty(
        'artwork'.toJS,
        <Map<String, String>>[
          {'src': artwork, 'sizes': '512x512'},
        ].jsify(),
      );
    }
    final ctor = globalContext.getProperty<JSFunction?>('MediaMetadata'.toJS);
    final media = ctor?.callAsConstructor(init);
    if (media == null) return;
    session.setProperty('metadata'.toJS, media);
  } catch (_) {
    // Метаданные необязательны: плеер работает и без них.
  }
}
