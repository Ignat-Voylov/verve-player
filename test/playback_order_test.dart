import 'package:flutter_test/flutter_test.dart';
import 'package:verve/playback_order.dart';

void main() {
  test('без повтора последний трек сам не переходит дальше', () {
    expect(
      nextTrackIndex(
        current: 2,
        length: 3,
        shuffle: false,
        repeat: PlaybackRepeat.off,
        automatic: true,
      ),
      isNull,
    );
  });

  test('ручная кнопка «следующий» возвращается к началу', () {
    expect(
      nextTrackIndex(
        current: 2,
        length: 3,
        shuffle: false,
        repeat: PlaybackRepeat.off,
        automatic: false,
      ),
      0,
    );
  });

  test('повтор всего списка переходит с последнего на первый', () {
    expect(
      nextTrackIndex(
        current: 2,
        length: 3,
        shuffle: false,
        repeat: PlaybackRepeat.all,
        automatic: true,
      ),
      0,
    );
  });

  test('повтор одного трека оставляет текущий', () {
    expect(
      nextTrackIndex(
        current: 1,
        length: 3,
        shuffle: true,
        repeat: PlaybackRepeat.one,
        automatic: true,
      ),
      1,
    );
  });

  test('случайный порядок никогда не выбирает текущий трек', () {
    // randomInt(3) = 2 при четырёх треках: индекс 2 — это текущий,
    // поэтому выбор сдвигается на следующий (3).
    expect(
      nextTrackIndex(
        current: 2,
        length: 4,
        shuffle: true,
        repeat: PlaybackRepeat.off,
        automatic: false,
        randomInt: (_) => 2,
      ),
      3,
    );
    expect(
      nextTrackIndex(
        current: 2,
        length: 4,
        shuffle: true,
        repeat: PlaybackRepeat.off,
        automatic: false,
        randomInt: (_) => 0,
      ),
      0,
    );
  });

  test('предыдущий трек идёт по кругу, а в случайном режиме — не текущий', () {
    expect(previousTrackIndex(current: 0, length: 3, shuffle: false), 2);
    expect(
      previousTrackIndex(
        current: 1,
        length: 3,
        shuffle: true,
        randomInt: (_) => 1,
      ),
      2,
    );
  });

  // ShuffleHistory: детерминированный randomInt (всегда 0) делает
  // перемешивание воспроизводимым, поэтому ожидания можно проверить точно.
  int zero(int max) => 0;

  test('случайный круг проходит все треки ровно один раз', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 5);
    final played = <int>[0];
    for (var i = 0; i < 4; i++) {
      final next = history.next(played.last, 5)!;
      expect(played, isNot(contains(next)));
      played.add(next);
    }
    expect(played.toSet(), {0, 1, 2, 3, 4});
    expect(history.remainingInCycle, 0);
  });

  test('после полного круга начинается новый и не повторяет текущий', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 4);
    final first = <int>[0];
    for (var i = 0; i < 3; i++) {
      first.add(history.next(first.last, 4)!);
    }
    // Круг закончился — следующий трек из нового круга не равен последнему.
    final next = history.next(first.last, 4)!;
    expect(next, isNot(first.last));
    expect(history.remainingInCycle, 2);
  });

  test('«назад» возвращает реально сыгранные треки, а не случайный', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 5);
    final second = history.next(0, 5)!;
    history.next(second, 5);
    expect(history.previous(5), second);
    expect(history.previous(5), 0);
    // В самом начале ручная кнопка не останавливает музыку.
    expect(history.previous(5), 0);
  });

  test('«вперёд» после «назад» возвращает тот же трек, а не новый', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 5);
    final second = history.next(0, 5)!;
    final third = history.next(second, 5)!;
    expect(history.previous(5), second);
    expect(history.next(second, 5), third);
  });

  test('peekNext предсказывает тот же трек, что вернёт next', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 4);
    final peek = history.peekNext(0, 4);
    expect(history.next(0, 4), peek);
  });

  test('upcoming показывает остаток круга и совпадает с next', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 4);
    final upcoming = history.upcoming(0, 4);
    expect(upcoming.length, 3);
    var current = 0;
    for (final expected in upcoming) {
      current = history.next(current, 4)!;
      expect(current, expected);
    }
  });

  test('в списке из одного трека круг остаётся на нём', () {
    final history = ShuffleHistory(randomInt: zero);
    history.reset(0, 1);
    expect(history.next(0, 1), 0);
    expect(history.previous(1), 0);
  });
}
