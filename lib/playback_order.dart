import 'dart:math' as math;

// ПОРЯДОК ВОСПРОИЗВЕДЕНИЯ
// Отдельная чистая логика: какой трек играть следующим. Её используют
// и контроллер плеера, и тесты — без аудиоплагина и без интерфейса.
enum PlaybackRepeat { off, all, one }

final math.Random _random = math.Random();

// Следующий трек или null, если список закончился и повтор выключен.
//
// automatic == true — трек закончился сам. В этом режиме «повтор одного»
// возвращает текущий трек, а «без повтора» на последнем треке — null.
// Ручное нажатие «следующий» на последнем треке всегда возвращается к
// началу: пользователь явно просит играть дальше.
int? nextTrackIndex({
  required int current,
  required int length,
  required bool shuffle,
  required PlaybackRepeat repeat,
  required bool automatic,
  int Function(int max)? randomInt,
}) {
  if (length <= 0) return null;
  if (automatic && repeat == PlaybackRepeat.one) {
    return current.clamp(0, length - 1);
  }
  if (shuffle) {
    if (length == 1) return 0;
    // Любой трек, кроме текущего: иначе «следующий» иногда ничего не меняет.
    final pick = (randomInt ?? _random.nextInt)(length - 1);
    final safe = pick.clamp(0, length - 2);
    return safe >= current ? safe + 1 : safe;
  }
  final next = current + 1;
  if (next < length) return next;
  if (repeat == PlaybackRepeat.all || !automatic) return 0;
  return null;
}

// Предыдущий трек: в случайном режиме тоже любой, кроме текущего,
// в обычном — по кругу. Ручная кнопка никогда не останавливает музыку.
int previousTrackIndex({
  required int current,
  required int length,
  required bool shuffle,
  int Function(int max)? randomInt,
}) {
  if (length <= 0) return 0;
  if (!shuffle) return (current - 1 + length) % length;
  if (length == 1) return 0;
  final pick = (randomInt ?? _random.nextInt)(length - 1);
  final safe = pick.clamp(0, length - 2);
  return safe >= current ? safe + 1 : safe;
}
