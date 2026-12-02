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
}
