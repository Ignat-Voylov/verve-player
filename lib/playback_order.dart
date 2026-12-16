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

// Предыдущий трек: в обычном режиме — по кругу. В случайном режиме
// контроллер использует историю прослушивания (см. ShuffleHistory), чтобы
// «назад» возвращал именно тот трек, который играл до текущего.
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

// СЛУЧАЙНЫЙ ПОРЯДОК БЕЗ ПОВТОРОВ ВНУТРИ КРУГА
// Мешок хранит ещё не сыгранные треки текущего круга. Когда мешок пуст,
// начинается новый круг: индексы снова перемешиваются, а история при этом
// не стирается — поэтому «назад» всегда возвращает реально сыгранные треки.
//
// forward — часть истории впереди текущей позиции. Если пользователь нажал
// «назад», а затем «вперёд», мы возвращаемся к тому же треку, а не тянем
// новый случайный из мешка.
class ShuffleHistory {
  ShuffleHistory({int Function(int max)? randomInt})
    : _randomInt = randomInt ?? _random.nextInt;

  final int Function(int max) _randomInt;

  List<int> _order = const [];
  List<int> _bag = [];
  int _pos = -1;

  // Начать новый круг с текущего трека (включение режима, выбор из списка).
  void reset(int current, int length) {
    if (length <= 0) {
      _order = const [];
      _bag = [];
      _pos = -1;
      return;
    }
    final safe = current.clamp(0, length - 1);
    _order = [safe];
    _pos = 0;
    _bag = _shuffleExcept(safe, length);
  }

  // Что сыграет следующим — без изменения истории. Нужно для кроссфейда и
  // просмотра очереди. Если круг закончился, мешок нового круга готовится
  // сразу, поэтому следующий трек уже известен.
  int? peekNext(int current, int length) {
    if (length <= 0) return null;
    if (_pos >= 0 && _pos < _order.length - 1) return _order[_pos + 1];
    _ensureBag(current, length);
    if (_bag.isEmpty) return current.clamp(0, length - 1);
    return _bag.first;
  }

  // Перейти к следующему треку. Сначала доигрываем «вперёд» по истории,
  // затем берём новый трек из мешка. Пустой мешок — новый круг.
  int? next(int current, int length) {
    if (length <= 0) return null;
    if (_pos >= 0 && _pos < _order.length - 1) {
      _pos++;
      return _order[_pos];
    }
    _ensureBag(current, length);
    if (_bag.isEmpty) {
      // В списке всего один трек: он и остаётся текущим.
      final only = current.clamp(0, length - 1);
      _order = [only];
      _pos = 0;
      return only;
    }
    final pick = _bag.removeAt(0);
    _append(pick);
    return pick;
  }

  // Принять трек, который уже начал играть (кроссфейд): он был выбран
  // через peekNext, поэтому просто фиксируем его в истории.
  int adopt(int current, int length, int target) {
    if (length <= 0) return 0;
    final safe = target.clamp(0, length - 1);
    if (_pos >= 0 && _pos < _order.length - 1 && _order[_pos + 1] == safe) {
      _pos++;
      return safe;
    }
    _bag.remove(safe);
    _append(safe);
    return safe;
  }

  // Реально предыдущий трек из истории. В самом начале возвращаем текущий:
  // ручная кнопка не должна останавливать музыку.
  int? previous(int length) {
    if (length <= 0 || _order.isEmpty) return null;
    if (_pos > 0) _pos--;
    return _order[_pos];
  }

  // Ближайшие треки: сначала остаток истории впереди, затем текущий мешок.
  // Когда мешок пуст, следующий круг ещё не перемешан — список заканчивается.
  List<int> upcoming(int current, int length, {int limit = 200}) {
    if (length <= 0) return const [];
    final out = <int>[];
    for (var i = _pos + 1; i < _order.length && out.length < limit; i++) {
      out.add(_order[i]);
    }
    for (final index in _bag) {
      if (out.length >= limit) break;
      if (index >= 0 && index < length) out.add(index);
    }
    return out;
  }

  int get remainingInCycle => _bag.length;

  void _append(int value) {
    if (_pos >= 0 && _pos < _order.length - 1) {
      _order = _order.sublist(0, _pos + 1);
    }
    _order.add(value);
    _pos = _order.length - 1;
  }

  void _ensureBag(int current, int length) {
    if (_bag.isNotEmpty || length <= 1) return;
    _bag = _shuffleExcept(current.clamp(0, length - 1), length);
  }

  List<int> _shuffleExcept(int current, int length) {
    final list = [
      for (var i = 0; i < length; i++)
        if (i != current) i,
    ];
    for (var i = list.length - 1; i > 0; i--) {
      final j = _randomInt(i + 1).clamp(0, i);
      final tmp = list[i];
      list[i] = list[j];
      list[j] = tmp;
    }
    return list;
  }
}
