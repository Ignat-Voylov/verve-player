import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verve/library/track_meta.dart';
import 'package:verve/track.dart';

// Собираем крошечные файлы нужных форматов прямо в тесте: парсеру хватает
// заголовков, настоящий звук ему не нужен.

Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

Uint8List _u32be(int value) => _bytes([
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
]);

Uint8List _u32le(int value) => _bytes([
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
]);

List<int> _syncSafe(int value) => [
  (value >> 21) & 0x7F,
  (value >> 14) & 0x7F,
  (value >> 7) & 0x7F,
  value & 0x7F,
];

Uint8List _id3Frame(String id, List<int> body) {
  return _bytes([...ascii.encode(id), ..._u32be(body.length), 0, 0, ...body]);
}

Uint8List _textFrame(String id, String text, {bool utf16 = true}) {
  if (!utf16) return _id3Frame(id, [0, ...latin1.encode(text)]);
  final body = <int>[1, 0xFF, 0xFE];
  for (final unit in text.codeUnits) {
    body.add(unit & 0xFF);
    body.add((unit >> 8) & 0xFF);
  }
  return _id3Frame(id, body);
}

// APIC: кодировка, MIME, тип (3 = обложка), описание, картинка.
Uint8List _apicFrame(List<int> image, {String mime = "image/png"}) {
  return _id3Frame("APIC", [
    0,
    ...latin1.encode(mime),
    0,
    3,
    0, // пустое описание
    ...image,
  ]);
}

Uint8List _flacPictureBlock(List<int> image) {
  final mime = latin1.encode("image/png");
  final description = latin1.encode("front");
  return _bytes([
    ..._u32be(3), // тип: обложка
    ..._u32be(mime.length),
    ...mime,
    ..._u32be(description.length),
    ...description,
    ..._u32be(1), // ширина
    ..._u32be(1), // высота
    ..._u32be(24), // глубина цвета
    ..._u32be(0), // число цветов
    ..._u32be(image.length),
    ...image,
  ]);
}

Uint8List _id3v23(List<Uint8List> frames, {int padding = 24}) {
  final body = <int>[for (final frame in frames) ...frame];
  final size = body.length + padding;
  return _bytes([
    0x49,
    0x44,
    0x33, // ID3
    3,
    0,
    0,
    ..._syncSafe(size),
    ...body,
    ...List<int>.filled(padding, 0),
  ]);
}

Uint8List _id3v1({String? title, String? artist}) {
  final bytes = List<int>.filled(128, 0);
  bytes[0] = 0x54; // T
  bytes[1] = 0x41; // A
  bytes[2] = 0x47; // G
  void write(int offset, String value) {
    final encoded = latin1.encode(value);
    for (var i = 0; i < encoded.length && i < 30; i++) {
      bytes[offset + i] = encoded[i];
    }
  }

  if (title != null) write(3, title);
  if (artist != null) write(33, artist);
  return _bytes(bytes);
}

Uint8List _atom(String type, List<int> payload) =>
    _bytes([..._u32be(8 + payload.length), ...latin1.encode(type), ...payload]);

void main() {
  test('ID3v2.3: название, автор и длительность из тегов', () {
    final file = _id3v23([
      _textFrame("TIT2", "Rise Up"),
      _textFrame("TPE1", "Andra Day"),
      _textFrame("TLEN", "263000", utf16: false),
    ]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.title, "Rise Up");
    expect(meta.artist, "Andra Day");
    expect(meta.duration, const Duration(milliseconds: 263000));
  });

  test('ID3v2.3: встроенная обложка APIC', () {
    const image = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4];
    final file = _id3v23([_textFrame("TIT2", "Rise Up"), _apicFrame(image)]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.artwork, orderedEquals(image));
  });

  test('FLAC: блок PICTURE', () {
    const image = [0xFF, 0xD8, 0xFF, 0xE0, 9, 8, 7];
    final block = _flacPictureBlock(image);
    final file = _bytes([
      ...ascii.encode("fLaC"),
      0x86, // последний блок, тип PICTURE
      (block.length >> 16) & 0xFF,
      (block.length >> 8) & 0xFF,
      block.length & 0xFF,
      ...block,
    ]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.artwork, orderedEquals(image));
  });

  test('MP4: встроенная обложка covr', () {
    const image = [0x89, 0x50, 0x4E, 0x47, 4, 5, 6];
    final ilst = _atom("ilst", [
      ..._atom("covr", _atom("data", [0, 0, 0, 0, 0, 0, 0, 0, ...image])),
    ]);
    final meta = _atom("meta", [
      0, 0, 0, 0, // FullBox
      ...ilst,
    ]);
    final file = _bytes([
      ..._atom("ftyp", ascii.encode("M4A isom")),
      ..._atom("moov", meta),
    ]);

    final parsed = readTrackMeta(MemoryByteSource(file));
    expect(parsed.artwork, orderedEquals(image));
  });

  test('MP3 без встроенной картинки оставляет artwork пустым', () {
    final file = _id3v23([_textFrame("TIT2", "Rise Up")]);
    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.artwork, isNull);
  });

  test('ID3v2.3: латиница и кириллица в UTF-16', () {
    final file = _id3v23([
      _textFrame("TIT2", "Проклятие фараона"),
      _textFrame("TPE1", "Chechil"),
    ]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.title, "Проклятие фараона");
    expect(meta.artist, "Chechil");
  });

  test('ID3v2.4: синхробезопасный размер кадра', () {
    final body = <int>[1, 0xFF, 0xFE];
    for (final unit in "Rise Up".codeUnits) {
      body.add(unit & 0xFF);
      body.add((unit >> 8) & 0xFF);
    }
    final frame = <int>[
      ...ascii.encode("TIT2"),
      ..._syncSafe(body.length),
      0,
      0,
      ...body,
    ];
    final tag = _bytes([
      0x49,
      0x44,
      0x33,
      4,
      0,
      0,
      ..._syncSafe(frame.length),
      ...frame,
    ]);

    final meta = readTrackMeta(MemoryByteSource(tag));
    expect(meta.title, "Rise Up");
  });

  test('ID3v1 работает, когда ID3v2 нет', () {
    final file = _bytes([
      ...List<int>.filled(900, 0),
      ..._id3v1(title: "Old Song", artist: "Old Band"),
    ]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.title, "Old Song");
    expect(meta.artist, "Old Band");
  });

  test('MP4: ©nam, ©ART и длительность из mvhd', () {
    final ilst = _atom("ilst", [
      ..._atom(
        "\u00A9nam",
        _atom("data", [0, 0, 0, 1, 0, 0, 0, 0, ...utf8.encode("Rise Up")]),
      ),
      ..._atom(
        "\u00A9ART",
        _atom("data", [0, 0, 0, 1, 0, 0, 0, 0, ...utf8.encode("Andra Day")]),
      ),
    ]);
    final mvhd = _atom("mvhd", [
      0, 0, 0, 0, // версия и флаги
      0, 0, 0, 0, // создан
      0, 0, 0, 0, // изменён
      ..._u32be(1000), // масштаб времени
      ..._u32be(150000), // длительность: 150 секунд
      ...List<int>.filled(80, 0),
    ]);
    final meta = _atom("meta", [
      0, 0, 0, 0, // FullBox: версия и флаги
      ...ilst,
    ]);
    final file = _bytes([
      ..._atom("ftyp", ascii.encode("M4A isom")),
      ..._atom("moov", [...mvhd, ..._atom("udta", meta)]),
    ]);

    final parsed = readTrackMeta(MemoryByteSource(file));
    expect(parsed.title, "Rise Up");
    expect(parsed.artist, "Andra Day");
    expect(parsed.duration, const Duration(seconds: 150));
  });

  test('FLAC: VORBIS_COMMENT и STREAMINFO', () {
    final streamInfo = List<int>.filled(34, 0);
    // 44 100 Гц и 132 300 сэмплов (3 секунды) — так, как их читает парсер.
    streamInfo[10] = 0x0A;
    streamInfo[11] = 0xC4;
    streamInfo[12] = 0x40;
    streamInfo[13] = 0x00;
    streamInfo[14] = 0x00;
    streamInfo[15] = 0x02;
    streamInfo[16] = 0x04;
    streamInfo[17] = 0xCC;

    final comments = <int>[
      ..._u32le(0), // длина вендора
      ..._u32le(2), // количество полей
      ..._u32le(10),
      ...utf8.encode("TITLE=Song"),
      ..._u32le(11),
      ...utf8.encode("ARTIST=Band"),
    ];
    final file = _bytes([
      ...ascii.encode("fLaC"),
      0x00, 0x00, 0x00, 34, // STREAMINFO
      ...streamInfo,
      0x84, 0x00, 0x00, comments.length, // VORBIS_COMMENT, последний блок
      ...comments,
    ]);

    final parsed = readTrackMeta(MemoryByteSource(file));
    expect(parsed.title, "Song");
    expect(parsed.artist, "Band");
    expect(parsed.duration, const Duration(seconds: 3));
  });

  test('WAV: LIST INFO и длительность по data/byteRate', () {
    final fmt = <int>[
      1, 0, // PCM
      1, 0, // моно
      ..._u32le(44100),
      ..._u32le(176400),
      4, 0,
      16, 0,
    ];
    final info = <int>[
      ...ascii.encode("INFO"),
      0x49, 0x4E, 0x41, 0x4D, // INAM
      ..._u32le(4),
      ...ascii.encode("Song"),
      0x49, 0x41, 0x52, 0x54, // IART
      ..._u32le(4),
      ...ascii.encode("Band"),
    ];
    final file = _bytes([
      ...ascii.encode("RIFF"),
      ..._u32le(0),
      ...ascii.encode("WAVE"),
      ...ascii.encode("fmt "),
      ..._u32le(fmt.length),
      ...fmt,
      ...ascii.encode("LIST"),
      ..._u32le(info.length),
      ...info,
      ...ascii.encode("data"),
      ..._u32le(352800), // два байта на секунду × 2
    ]);

    final parsed = readTrackMeta(MemoryByteSource(file));
    expect(parsed.title, "Song");
    expect(parsed.artist, "Band");
    expect(parsed.duration, const Duration(seconds: 2));
  });

  test('битые данные не бросают исключение', () {
    final meta = readTrackMeta(MemoryByteSource(_bytes([1, 2, 3, 4])));
    expect(meta.isEmpty, isTrue);
  });

  test(
    'MP3 без тегов: длительность по кадрам, ложные синхробайты пропускаются',
    () {
      // Кадр MPEG1 Layer III, 128 кбит/с, 44,1 кГц, стерео.
      const frameLength = 417;
      Uint8List frame() => _bytes([
        0xFF,
        0xFB,
        0x90,
        0x64,
        ...List<int>.filled(frameLength - 4, 0),
      ]);
      final audio = <int>[
        0xFF, 0xFE, 0x54, 0x00, // ложный «синхробайт» из текста
        ...frame(),
        ...frame(),
        ...frame(),
      ];
      final file = _bytes([
        ..._id3v23([_textFrame("TIT2", "Rise Up")]),
        ...audio,
      ]);

      final meta = readTrackMeta(MemoryByteSource(file));
      expect(meta.title, "Rise Up");
      expect(meta.duration, isNotNull);
      // Три кадра по 417 байт при 128 кбит/с — около 0,08 с.
      expect(meta.duration!.inMilliseconds, inInclusiveRange(70, 90));
    },
  );

  test('ID3v2.3: из нескольких значений в кадре берётся первое', () {
    // Так пишет сайт-теггер: сначала нормальное название, затем его же
    // копия в CP1251 и подпись сайта, всё через NUL.
    final body = <int>[
      0, // ISO-8859-1
      ...latin1.encode("Song"),
      0,
      ...latin1.encode("Some site"),
    ];
    final file = _id3v23([_id3Frame("TIT2", body), _textFrame("TPE1", "Band")]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.title, "Song");
    expect(meta.artist, "Band");
  });

  test('HTML-мнемоники в тегах раскодируются', () {
    // Так бывает у файлов с сайтов: кириллица записана числовыми кодами.
    final file = _id3v23([
      _textFrame(
        "TIT2",
        "&#1055;&#1088;&#1086;&#1082;&#1083;&#1103;&#1090;&#1080;&#1077; "
            "&#1092;&#1072;&#1088;&#1072;&#1086;&#1085;&#1072;",
      ),
      _textFrame("TPE1", "Chechil &amp; Co"),
    ]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.title, "Проклятие фараона");
    expect(meta.artist, "Chechil & Co");
  });

  test('HTML-мнемоники, CP1251 и подпись сайта приводятся к названию', () {
    // Так выглядит тег у файлов с trekov.net: название в мнемониках,
    // его же копия байтами CP1251 и подпись сайта.
    final file = _id3v23([
      _textFrame(
        "TIT2",
        "&#1055;&#1088;&#1086;&#1082;&#1083;&#1103;&#1090;&#1080;&#1077; "
            "&#1092;&#1072;&#1088;&#1072;&#1086;&#1085;&#1072; , "
            "&#207;&#240;&#238;&#234;&#235;&#255;&#242;&#232;&#229; "
            "&#244;&#224;&#240;&#224;&#238;&#237;&#224; (trekov.net)",
      ),
    ]);

    final meta = readTrackMeta(MemoryByteSource(file));
    expect(meta.title, "Проклятие фараона");
  });

  test('formatDuration: минуты и часы', () {
    expect(formatDuration(const Duration(seconds: 7)), "0:07");
    expect(formatDuration(const Duration(minutes: 3, seconds: 7)), "3:07");
    expect(
      formatDuration(const Duration(hours: 1, minutes: 2, seconds: 7)),
      "1:02:07",
    );
  });
}
