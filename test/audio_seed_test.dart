import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:verve/library/audio_store.dart';
import 'package:verve/library/audio_store_io.dart';

// Встроенные примеры один раз копируются в музыкальную папку и дальше
// живут как обычные файлы. Проверяем, что копирование не перезаписывает
// то, что пользователь уже положил сам.
void main() {
  test('примеры копируются в папку и не перезаписывают файлы', () async {
    final dir = await Directory.systemTemp.createTemp('verve_seed_test');
    addTearDown(() => dir.delete(recursive: true));

    final store = IoAudioStore();
    final first = Uint8List.fromList([1, 2, 3]);
    final added = await store.seedSamples(dir.path, [
      PickedAudio(name: 'dreams.mp3', bytes: first),
    ]);
    expect(added, 1);
    expect(File(p.join(dir.path, 'dreams.mp3')).readAsBytesSync(), first);

    // Повторный запуск с другим содержимым не должен трогать файл.
    final second = await store.seedSamples(dir.path, [
      PickedAudio(name: 'dreams.mp3', bytes: Uint8List.fromList([9, 9])),
    ]);
    expect(second, 0);
    expect(File(p.join(dir.path, 'dreams.mp3')).readAsBytesSync(), first);
  });

  test('без байтов пример пропускается', () async {
    final dir = await Directory.systemTemp.createTemp('verve_seed_test');
    addTearDown(() => dir.delete(recursive: true));

    final added = await IoAudioStore().seedSamples(dir.path, const [
      PickedAudio(name: 'empty.mp3'),
    ]);
    expect(added, 0);
    expect(File(p.join(dir.path, 'empty.mp3')).existsSync(), isFalse);
  });

  test('перенос копирует файл и удаляет его из старой папки', () async {
    final root = await Directory.systemTemp.createTemp('verve_move_test');
    addTearDown(() => root.delete(recursive: true));
    final from = Directory(p.join(root.path, 'old'));
    final to = Directory(p.join(root.path, 'new'));
    await from.create(recursive: true);
    final source = File(p.join(from.path, 'song.mp3'));
    await source.writeAsBytes([1, 2, 3]);

    await IoAudioStore().moveAll(from.path, to.path);

    expect(source.existsSync(), isFalse);
    final moved = File(p.join(to.path, 'song.mp3'));
    expect(moved.existsSync(), isTrue);
    expect(await moved.readAsBytes(), [1, 2, 3]);
  });

  test(
    'перенос не перезаписывает одноимённый файл и оставляет источник',
    () async {
      final root = await Directory.systemTemp.createTemp('verve_move_test');
      addTearDown(() => root.delete(recursive: true));
      final from = Directory(p.join(root.path, 'old'));
      final to = Directory(p.join(root.path, 'new'));
      await from.create(recursive: true);
      await to.create(recursive: true);
      final source = File(p.join(from.path, 'song.mp3'));
      await source.writeAsBytes([1, 2, 3]);
      final existing = File(p.join(to.path, 'song.mp3'));
      await existing.writeAsBytes([9, 9, 9]);

      await IoAudioStore().moveAll(from.path, to.path);

      expect(source.existsSync(), isTrue);
      expect(await source.readAsBytes(), [1, 2, 3]);
      expect(await existing.readAsBytes(), [9, 9, 9]);
    },
  );

  test('перенос сохраняет вложенные папки и пропускает не-аудио', () async {
    final root = await Directory.systemTemp.createTemp('verve_move_test');
    addTearDown(() => root.delete(recursive: true));
    final from = Directory(p.join(root.path, 'old'));
    final to = Directory(p.join(root.path, 'new'));
    final nested = Directory(p.join(from.path, 'album'));
    await nested.create(recursive: true);
    final track = File(p.join(nested.path, 'track.flac'));
    await track.writeAsBytes([4, 5]);
    final cover = File(p.join(nested.path, 'cover.jpg'));
    await cover.writeAsBytes([7]);

    await IoAudioStore().moveAll(from.path, to.path);

    expect(track.existsSync(), isFalse);
    expect(File(p.join(to.path, 'album', 'track.flac')).existsSync(), isTrue);
    // Картинки не музыка: их перенос не трогает.
    expect(cover.existsSync(), isTrue);
  });
}
