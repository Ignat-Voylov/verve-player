import 'dart:convert';
import 'dart:typed_data';

// МЕТАДАННЫЕ ТРЕКА
// Читаем теги прямо из файла: ID3 (mp3), MP4/M4A, FLAC, OGG/Opus и WAV.
// Парсер работает через абстрактный источник байтов, поэтому одинаково
// годится и для файла на диске, и для байтов, выбранных в браузере.
// Теги важнее имени файла: «Rise Up.mp3» с прописанным автором покажет
// автора, а не «Неизвестный исполнитель».
class TrackMeta {
  const TrackMeta({this.title, this.artist, this.duration, this.artwork});

  final String? title;
  final String? artist;
  final Duration? duration;

  // Байты обложки из тегов файла. null — встроенной картинки нет.
  final Uint8List? artwork;

  bool get isEmpty =>
      title == null && artist == null && duration == null && artwork == null;

  static const TrackMeta empty = TrackMeta();
}

// Произвольный доступ к байтам: в памяти или в файле.
abstract class ByteSource {
  int get length;

  // Читает не больше count байт; за концом файла возвращает что осталось.
  Uint8List read(int offset, int count);
}

class MemoryByteSource implements ByteSource {
  MemoryByteSource(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int offset, int count) {
    if (offset < 0) offset = 0;
    if (offset >= bytes.length || count <= 0) return Uint8List(0);
    final end = offset + count > bytes.length ? bytes.length : offset + count;
    return Uint8List.sublistView(bytes, offset, end);
  }
}

// Главная точка входа: определяем формат по первым байтам.
TrackMeta readTrackMeta(ByteSource source) {
  final meta = _Meta();
  try {
    final head = source.read(0, 12);
    if (_ascii(head, 0, 3) == 'ID3') {
      _parseId3v2(source, meta);
    } else if (_ascii(head, 0, 4) == 'fLaC') {
      _parseFlac(source, meta);
    } else if (_ascii(head, 0, 4) == 'OggS') {
      _parseOgg(source, meta);
    } else if (_ascii(head, 0, 4) == 'RIFF' && _ascii(head, 8, 4) == 'WAVE') {
      _parseWav(source, meta);
    } else if (_ascii(head, 4, 4) == 'ftyp') {
      _parseMp4(source, meta);
    } else {
      _parseMp3Frames(source, meta, 0);
    }
  } catch (_) {
    // Битый или незнакомый файл не должен ломать добавление музыки.
  }
  // ID3v1 лежит в последних 128 байтах и годится как запасной вариант.
  if (meta.title == null || meta.artist == null) {
    _parseId3v1(source, meta);
  }
  return meta.build();
}

class _Meta {
  String? title;
  String? artist;
  Duration? duration;
  Uint8List? artwork;

  TrackMeta build() => TrackMeta(
    title: _clean(title),
    artist: _clean(artist),
    duration: duration,
    artwork: artwork,
  );

  static String? _clean(String? value) {
    var text = value?.replaceAll('\u0000', '').trim();
    if (text == null || text.isEmpty) return null;
    text = _normalizeTagText(text);
    return text.isEmpty ? null : text;
  }
}

// Приводим текст тега к тому, что должен увидеть человек: раскодируем
// HTML-мнемоники, чиним кириллицу, записанную байтами CP1251, и убираем
// приписку сайта, продублировавшую название.
String _normalizeTagText(String value) {
  var text = _unescapeEntities(value);
  text = _repairCp1251(text).trim();
  return _stripDuplicateSiteSuffix(text);
}

// Сайты-каталоги иногда сохраняют русский текст как байты CP1251, выданные
// за Latin-1: «Ïðîêëÿòèå» вместо «Проклятие». Проверяем каждое слово: если
// в нём много таких символов и после перекодировки получается кириллица —
// берём её.
String _repairCp1251(String value) =>
    value.replaceAllMapped(_wordPattern, (match) => _repairWord(match[0]!));

String _repairWord(String word) {
  var latin = 0;
  var cyrillic = 0;
  for (final code in word.codeUnits) {
    if (code >= 0x0400 && code <= 0x04FF) cyrillic++;
    if (code >= 0x00C0 && code <= 0x00FF) latin++;
  }
  if (latin < 4 || cyrillic > 0) return word;
  final bytes = Uint8List.fromList([
    for (final code in word.codeUnits)
      if (code <= 0xFF) code else 0x3F,
  ]);
  final decoded = _cp1251(bytes);
  var decodedCyrillic = 0;
  for (final code in decoded.codeUnits) {
    if (code >= 0x0400 && code <= 0x04FF) decodedCyrillic++;
  }
  // Меняем слово, только если кириллицы в нём явно больше половины.
  return decodedCyrillic >= 4 && decodedCyrillic * 2 >= decoded.length
      ? decoded
      : word;
}

final RegExp _wordPattern = RegExp(r'\S+', unicode: true);

// Минимальный декодер CP1251: буквы занимают непрерывный диапазон,
// пунктуация из верхней половины таблицы почти не встречается в тегах.
String _cp1251(Uint8List bytes) {
  final out = StringBuffer();
  for (final byte in bytes) {
    if (byte >= 0xC0) {
      out.writeCharCode(
        byte <= 0xDF ? 0x0410 + (byte - 0xC0) : 0x0430 + (byte - 0xE0),
      );
    } else if (byte == 0xA8) {
      out.write('\u0401');
    } else if (byte == 0xB8) {
      out.write('\u0451');
    } else {
      out.writeCharCode(byte);
    }
  }
  return out.toString();
}

// «Проклятие фараона , Проклятие фараона (trekov.net)» → «Проклятие фараона».
// Убираем хвост только если он повторяет название и заканчивается доменом.
String _stripDuplicateSiteSuffix(String value) {
  final match = _duplicateSitePattern.firstMatch(value);
  if (match == null) return value;
  final head = match.group(1)!.trim();
  final duplicate = match.group(2)!.trim();
  if (head.isEmpty) return value;
  if (_lettersOnly(head) != _lettersOnly(duplicate)) return value;
  return head;
}

String _lettersOnly(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{N}]+', unicode: true),
  '',
);

final RegExp _duplicateSitePattern = RegExp(
  r'^(.*?)\s*,\s*(.+?)\s*\(([\w-]+(?:\.[\w-]+)+)\)\s*$',
  caseSensitive: false,
  unicode: true,
);

// Некоторые программы и сайты пишут теги в виде HTML-мнемоник:
// «&#1055;&#1088;&#1080;...» вместо «При...». Декодируем их, чтобы списки
// и плеер показывали нормальный текст. Двойное экранирование встречается
// тоже, поэтому проходов два.
String _unescapeEntities(String value) {
  if (!value.contains('&')) return value;
  var text = value;
  for (var pass = 0; pass < 2 && text.contains('&'); pass++) {
    final next = text.replaceAllMapped(_entityPattern, (match) {
      final body = match.group(1)!;
      if (body.startsWith('#')) {
        final hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
        final digits = hex ? body.substring(2) : body.substring(1);
        final code = int.tryParse(digits, radix: hex ? 16 : 10);
        if (code == null || code <= 0 || code > 0x10FFFF) return match[0]!;
        return String.fromCharCode(code);
      }
      return _namedEntities[body] ?? match[0]!;
    });
    if (next == text) break;
    text = next;
  }
  return text;
}

final RegExp _entityPattern = RegExp(
  r'&(#\d{1,7}|#[xX][0-9a-fA-F]{1,6}|amp|lt|gt|quot|apos|nbsp);',
);

const Map<String, String> _namedEntities = {
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': '\u00A0',
};

// ID3v2 ---------------------------------------------------------------

void _parseId3v2(ByteSource source, _Meta meta) {
  final header = source.read(0, 10);
  if (header.length < 10) return;
  final major = header[3];
  final flags = header[5];
  final size = _syncSafe(header, 6);
  if (size <= 0) return;
  final tagEnd = (10 + size).clamp(0, source.length);

  var data = source.read(10, size);
  // Флаг «unsynchronisation»: 0xFF 0x00 нужно схлопнуть в 0xFF.
  if ((flags & 0x80) != 0) data = _deUnsync(data);

  var pos = 0;
  if ((flags & 0x40) != 0 && data.length >= 4) {
    // Расширенный заголовок: в v2.4 размер синхробезопасный, в v2.3 обычный.
    pos += major == 4 ? _syncSafe(data, 0) : 4 + _u32(data, 0);
  }

  final idLength = major == 2 ? 3 : 4;
  final frameHeader = major == 2 ? 6 : 10;

  while (pos + frameHeader <= data.length) {
    final id = _ascii(data, pos, idLength);
    if (id.trim().isEmpty) break; // дальше только заполнение нулями
    var frameSize = major == 2
        ? (data[pos + 3] << 16) | (data[pos + 4] << 8) | data[pos + 5]
        : _u32(data, pos + 4);
    if (major == 4) {
      // По стандарту размер в v2.4 синхробезопасный. Обычный размер —
      // запасной вариант для программ, которые пишут его «как в v2.3».
      final safe = _syncSafe(data, pos + 4);
      if (safe > 0 && pos + frameHeader + safe <= data.length) {
        frameSize = safe;
      }
    }
    pos += frameHeader;
    if (frameSize <= 0 || pos + frameSize > data.length) break;
    final body = Uint8List.sublistView(data, pos, pos + frameSize);
    pos += frameSize;

    switch (id) {
      case 'TIT2':
      case 'TT2':
        meta.title ??= _id3Text(body);
      case 'TPE1':
      case 'TP1':
        meta.artist ??= _id3Text(body);
      case 'TLEN':
      case 'TLE':
        final ms = int.tryParse(_id3Text(body) ?? '');
        if (ms != null && ms > 0) {
          meta.duration ??= Duration(milliseconds: ms);
        }
      case 'APIC':
        meta.artwork ??= _id3Picture(body);
      case 'PIC':
        meta.artwork ??= _id3Picture(body, legacy: true);
    }
  }

  // Длительность из тега есть далеко не всегда — считаем по кадрам.
  if (meta.duration == null) _parseMp3Frames(source, meta, tagEnd);
}

String? _id3Text(Uint8List body) {
  if (body.isEmpty) return null;
  final encoding = body[0];
  final data = Uint8List.sublistView(body, 1);
  if (data.isEmpty) return null;
  final String text;
  switch (encoding) {
    case 0:
      text = _latin1(data);
    case 1:
      text = _utf16(data);
    case 2:
      text = _utf16(data, littleEndian: false);
    default:
      text = _decodeUtf8(data);
  }
  // В одном кадре может лежать несколько значений через NUL. Первое —
  // настоящее название, остальные часто записаны в другой кодировке
  // (например, сайт-теггер дублирует кириллицу в CP1251). Берём первое.
  for (final part in text.split('\u0000')) {
    final value = part.trim();
    if (value.isNotEmpty) return value;
  }
  return null;
}

// APIC (ID3v2.3/2.4): кодировка, MIME, тип картинки, описание, байты.
// PIC (ID3v2.2) отличается только трёхбуквенным форматом вместо MIME.
Uint8List? _id3Picture(Uint8List body, {bool legacy = false}) {
  if (body.length < 4) return null;
  final encoding = body[0];
  var pos = 1;
  if (legacy) {
    pos += 3;
  } else {
    final mimeEnd = body.indexOf(0, pos);
    if (mimeEnd < 0) return null;
    pos = mimeEnd + 1;
  }
  if (pos >= body.length) return null;
  pos++; // тип картинки (обложка, артист и т. п.) — нам не важен
  pos = _skipEncodedString(body, pos, encoding);
  if (pos < 0 || pos >= body.length) return null;
  final data = Uint8List.sublistView(body, pos);
  return data.isEmpty ? null : data;
}

// Перепрыгиваем строку описания вместе с завершающим нулём. UTF-16
// заканчивается двумя нулями на чётной границе, остальные — одним.
int _skipEncodedString(Uint8List data, int start, int encoding) {
  final wide = encoding == 1 || encoding == 2;
  if (!wide) {
    final end = data.indexOf(0, start);
    return end < 0 ? data.length : end + 1;
  }
  var i = start;
  if (i + 1 < data.length &&
      ((data[i] == 0xFF && data[i + 1] == 0xFE) ||
          (data[i] == 0xFE && data[i + 1] == 0xFF))) {
    i += 2;
  }
  while (i + 1 < data.length) {
    if (data[i] == 0 && data[i + 1] == 0) return i + 2;
    i += 2;
  }
  return data.length;
}

String _utf16(Uint8List data, {bool? littleEndian}) {
  var start = 0;
  var little = littleEndian;
  if (data.length >= 2) {
    if (data[0] == 0xFF && data[1] == 0xFE) {
      little = true;
      start = 2;
    } else if (data[0] == 0xFE && data[1] == 0xFF) {
      little = false;
      start = 2;
    }
  }
  little ??= true;
  final units = <int>[];
  for (var i = start; i + 1 < data.length; i += 2) {
    units.add(
      little ? data[i] | (data[i + 1] << 8) : (data[i] << 8) | data[i + 1],
    );
  }
  return String.fromCharCodes(units);
}

void _parseId3v1(ByteSource source, _Meta meta) {
  if (source.length < 128) return;
  final tail = source.read(source.length - 128, 128);
  if (_ascii(tail, 0, 3) != 'TAG') return;
  meta.title ??= _fixedText(tail, 3, 30);
  meta.artist ??= _fixedText(tail, 33, 30);
}

String? _fixedText(Uint8List data, int start, int length) {
  var end = start;
  while (end < start + length && end < data.length && data[end] != 0) {
    end++;
  }
  if (end <= start) return null;
  return _latin1(Uint8List.sublistView(data, start, end));
}

// MP3 без тегов: длительность по первому кадру (Xing/Info) или по битрейту.

void _parseMp3Frames(ByteSource source, _Meta meta, int start) {
  if (meta.duration != null) return;
  final from = start.clamp(0, source.length);
  final chunk = source.read(from, 64 * 1024);
  for (var i = 0; i + 4 <= chunk.length; i++) {
    if (chunk[i] != 0xFF || (chunk[i + 1] & 0xE0) != 0xE0) continue;
    final info = _mpegFrame(chunk, i);
    if (info == null) continue;
    // В обложках и текстах тоже встречаются байты 0xFF. Настоящий кадр
    // узнаём по цепочке: сразу за ним должен идти ещё один кадр.
    final frameLength = _frameLength(info, chunk, i);
    if (frameLength > 0 && i + frameLength + 4 <= chunk.length) {
      if (_mpegFrame(chunk, i + frameLength) == null) continue;
    }
    final audioStart = from + i;
    // Xing/Info: точное число кадров (важно для VBR).
    final xing = _xingFrames(chunk, i, info);
    if (xing != null) {
      final micros = xing * info.samplesPerFrame * 1000000 ~/ info.sampleRate;
      meta.duration = Duration(microseconds: micros);
      return;
    }
    if (info.bitrate > 0) {
      final bytes = source.length - audioStart;
      final micros = bytes * 8 * 1000000 ~/ info.bitrate;
      meta.duration = Duration(microseconds: micros);
      return;
    }
  }
}

int _frameLength(_MpegFrame info, Uint8List data, int offset) {
  if (offset + 3 > data.length) return 0;
  final padding = (data[offset + 2] >> 1) & 0x01;
  if (info.layer == 1) {
    return ((12 * info.bitrate ~/ info.sampleRate) + padding) * 4;
  }
  return (info.samplesPerFrame ~/ 8) * info.bitrate ~/ info.sampleRate +
      padding;
}

class _MpegFrame {
  const _MpegFrame({
    required this.bitrate,
    required this.sampleRate,
    required this.samplesPerFrame,
    required this.mono,
    required this.isMpeg1,
    required this.layer,
  });

  final int bitrate; // бит/с
  final int sampleRate;
  final int samplesPerFrame;
  final bool mono;
  final bool isMpeg1;
  final int layer;
}

const List<int> _bitratesV1L1 = [
  0,
  32,
  64,
  96,
  128,
  160,
  192,
  224,
  256,
  288,
  320,
  352,
  384,
  416,
  448,
  0,
];
const List<int> _bitratesV1L2 = [
  0,
  32,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  160,
  192,
  224,
  256,
  320,
  384,
  0,
];
const List<int> _bitratesV1L3 = [
  0,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  160,
  192,
  224,
  256,
  320,
  0,
];
const List<int> _bitratesV2L1 = [
  0,
  32,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  144,
  160,
  176,
  192,
  224,
  256,
  0,
];
const List<int> _bitratesV2L23 = [
  0,
  8,
  16,
  24,
  32,
  40,
  48,
  56,
  64,
  80,
  96,
  112,
  128,
  144,
  160,
  0,
];

_MpegFrame? _mpegFrame(Uint8List data, int offset) {
  if (offset + 4 > data.length) return null;
  final b1 = data[offset + 1];
  final b2 = data[offset + 2];
  final b3 = data[offset + 3];
  final versionBits = (b1 >> 3) & 0x03;
  if (versionBits == 1) return null; // зарезервировано
  final layerBits = (b1 >> 1) & 0x03;
  if (layerBits == 0) return null;
  final bitrateIndex = (b2 >> 4) & 0x0F;
  if (bitrateIndex == 0 || bitrateIndex == 15) return null;
  final sampleIndex = (b2 >> 2) & 0x03;
  if (sampleIndex == 3) return null;

  final isMpeg1 = versionBits == 3;
  final layer = 4 - layerBits; // 1, 2 или 3
  final table = isMpeg1
      ? (layer == 1
            ? _bitratesV1L1
            : layer == 2
            ? _bitratesV1L2
            : _bitratesV1L3)
      : (layer == 1 ? _bitratesV2L1 : _bitratesV2L23);
  final bitrate = table[bitrateIndex] * 1000;
  if (bitrate <= 0) return null;

  final sampleRate = switch (versionBits) {
    3 => const [44100, 48000, 32000][sampleIndex],
    2 => const [22050, 24000, 16000][sampleIndex],
    _ => const [11025, 12000, 8000][sampleIndex],
  };

  final samplesPerFrame = layer == 1
      ? 384
      : layer == 2
      ? 1152
      : (isMpeg1 ? 1152 : 576);

  return _MpegFrame(
    bitrate: bitrate,
    sampleRate: sampleRate,
    samplesPerFrame: samplesPerFrame,
    mono: ((b3 >> 6) & 0x03) == 3,
    isMpeg1: isMpeg1,
    layer: layer,
  );
}

int? _xingFrames(Uint8List data, int frameOffset, _MpegFrame info) {
  final sideInfo = info.isMpeg1 ? (info.mono ? 17 : 32) : (info.mono ? 9 : 17);
  final at = frameOffset + 4 + sideInfo;
  if (at + 12 > data.length) return null;
  final tag = _ascii(data, at, 4);
  if (tag != 'Xing' && tag != 'Info') return null;
  final flags = _u32(data, at + 4);
  if ((flags & 0x01) == 0) return null;
  final frames = _u32(data, at + 8);
  return frames > 0 ? frames : null;
}

// MP4 / M4A -----------------------------------------------------------

void _parseMp4(ByteSource source, _Meta meta) {
  final moov = _findAtom(source, 'moov');
  if (moov == null) return;
  final data = source.read(moov.start, moov.size);
  _mp4Meta(data, 0, data.length, meta);
}

({int start, int size})? _findAtom(ByteSource source, String type) {
  var pos = 0;
  while (pos + 8 <= source.length) {
    final head = source.read(pos, 16);
    if (head.length < 8) break;
    var size = _u32(head, 0);
    final name = _ascii(head, 4, 4);
    var header = 8;
    if (size == 1) {
      if (head.length < 16) break;
      size = _u64(head, 8);
      header = 16;
    } else if (size == 0) {
      size = source.length - pos;
    }
    if (size < header) break;
    if (name == type) return (start: pos + header, size: size - header);
    pos += size;
  }
  return null;
}

void _walkAtoms(
  Uint8List data,
  int start,
  int end,
  void Function(String type, int payloadStart, int payloadEnd) visit,
) {
  var pos = start;
  while (pos + 8 <= end) {
    var size = _u32(data, pos);
    final type = _ascii(data, pos + 4, 4);
    var header = 8;
    if (size == 1) {
      if (pos + 16 > end) break;
      size = _u64(data, pos + 8);
      header = 16;
    } else if (size == 0) {
      size = end - pos;
    }
    if (size < header || pos + size > end) break;
    visit(type, pos + header, pos + size);
    pos += size;
  }
}

void _mp4Meta(Uint8List data, int start, int end, _Meta meta) {
  _walkAtoms(data, start, end, (type, payloadStart, payloadEnd) {
    switch (type) {
      case 'mvhd':
        _mp4Duration(data, payloadStart, payloadEnd, meta);
      case 'udta':
        _mp4Meta(data, payloadStart, payloadEnd, meta);
      case 'meta':
        // FullBox: перед дочерними атомами идут 4 байта версии и флагов.
        _mp4Meta(data, payloadStart + 4, payloadEnd, meta);
      case 'ilst':
        _mp4Ilst(data, payloadStart, payloadEnd, meta);
    }
  });
}

void _mp4Duration(Uint8List data, int start, int end, _Meta meta) {
  if (meta.duration != null || start + 20 > end) return;
  final version = data[start];
  final int timescale;
  final int duration;
  if (version == 1) {
    if (start + 32 > end) return;
    timescale = _u32(data, start + 20);
    duration = _u64(data, start + 24);
  } else {
    timescale = _u32(data, start + 12);
    duration = _u32(data, start + 16);
  }
  if (timescale > 0 && duration > 0) {
    meta.duration = Duration(microseconds: duration * 1000000 ~/ timescale);
  }
}

void _mp4Ilst(Uint8List data, int start, int end, _Meta meta) {
  _walkAtoms(data, start, end, (type, payloadStart, payloadEnd) {
    if (type != '\u00A9nam' && type != '\u00A9ART' && type != 'covr') return;
    _walkAtoms(data, payloadStart, payloadEnd, (child, dataStart, dataEnd) {
      if (child != 'data' || dataEnd - dataStart < 8) return;
      if (type == 'covr') {
        // Первые 8 байт data-атома — тип данных и локаль.
        if (dataEnd - dataStart > 8) {
          meta.artwork ??= Uint8List.sublistView(data, dataStart + 8, dataEnd);
        }
        return;
      }
      final text = _decodeUtf8(
        Uint8List.sublistView(data, dataStart + 8, dataEnd),
      );
      if (type == '\u00A9nam') {
        meta.title ??= text;
      } else {
        meta.artist ??= text;
      }
    });
  });
}

// FLAC ----------------------------------------------------------------

void _parseFlac(ByteSource source, _Meta meta) {
  var pos = 4;
  while (pos + 4 <= source.length) {
    final head = source.read(pos, 4);
    if (head.length < 4) break;
    final isLast = (head[0] & 0x80) != 0;
    final type = head[0] & 0x7F;
    final size = (head[1] << 16) | (head[2] << 8) | head[3];
    pos += 4;
    if (size < 0 || pos + size > source.length) break;
    if (type == 0 && size >= 34) {
      final info = source.read(pos, 34);
      final sampleRate = (info[10] << 12) | (info[11] << 4) | (info[12] >> 4);
      final total =
          ((info[13] & 0x0F) << 32) |
          (info[14] << 24) |
          (info[15] << 16) |
          (info[16] << 8) |
          info[17];
      if (sampleRate > 0 && total > 0) {
        meta.duration ??= Duration(microseconds: total * 1000000 ~/ sampleRate);
      }
    } else if (type == 4) {
      _parseVorbisComment(source.read(pos, size), 0, meta);
    } else if (type == 6) {
      meta.artwork ??= _flacPicture(source.read(pos, size));
    }
    pos += size;
    if (isLast) break;
  }
}

// OGG / Opus ----------------------------------------------------------

void _parseOgg(ByteSource source, _Meta meta) {
  final head = source.read(0, 128 * 1024);
  final packets = <Uint8List>[];
  var pos = 0;
  while (pos + 27 <= head.length && packets.length < 4) {
    if (_ascii(head, pos, 4) != 'OggS') break;
    final segments = head[pos + 26];
    if (pos + 27 + segments > head.length) break;
    var dataLength = 0;
    for (var i = 0; i < segments; i++) {
      dataLength += head[pos + 27 + i];
    }
    final dataStart = pos + 27 + segments;
    if (dataStart + dataLength > head.length) break;
    packets.add(Uint8List.sublistView(head, dataStart, dataStart + dataLength));
    pos = dataStart + dataLength;
  }
  if (packets.isEmpty) return;

  final identification = packets.first;
  var sampleRate = 0;
  if (identification.length >= 16 && _ascii(identification, 1, 6) == 'vorbis') {
    sampleRate = _u32le(identification, 12);
  } else if (_ascii(identification, 0, 8) == 'OpusHead') {
    sampleRate = 48000; // гранулы Opus всегда считаются в 48 кГц
  }

  if (packets.length > 1) {
    final comments = packets[1];
    if (comments.length > 7 && _ascii(comments, 1, 6) == 'vorbis') {
      _parseVorbisComment(comments, 7, meta);
    } else if (comments.length > 8 && _ascii(comments, 0, 8) == 'OpusTags') {
      _parseVorbisComment(comments, 8, meta);
    }
  }

  if (sampleRate > 0 && meta.duration == null) {
    final tailStart = (source.length - 64 * 1024).clamp(0, source.length);
    final tail = source.read(tailStart, source.length - tailStart);
    var last = -1;
    for (var i = 0; i + 27 <= tail.length; i++) {
      if (tail[i] == 0x4F &&
          tail[i + 1] == 0x67 &&
          tail[i + 2] == 0x67 &&
          tail[i + 3] == 0x53) {
        last = i;
      }
    }
    if (last >= 0) {
      final granule = _u64le(tail, last + 6);
      if (granule > 0) {
        meta.duration ??= Duration(
          microseconds: granule * 1000000 ~/ sampleRate,
        );
      }
    }
  }
}

// Блок PICTURE одинаков в FLAC и в Ogg/Opus (METADATA_BLOCK_PICTURE):
// тип, MIME, описание, размеры и сами байты картинки.
Uint8List? _flacPicture(Uint8List data) {
  if (data.length < 8) return null;
  var pos = 4; // тип картинки
  final mimeLength = _u32(data, pos);
  pos += 4;
  if (mimeLength < 0 || pos + mimeLength + 4 > data.length) return null;
  pos += mimeLength;
  final descriptionLength = _u32(data, pos);
  pos += 4;
  if (descriptionLength < 0 || pos + descriptionLength + 20 > data.length) {
    return null;
  }
  pos += descriptionLength + 16; // размеры: ширина, высота, глубина, цвета
  final pictureLength = _u32(data, pos);
  pos += 4;
  if (pictureLength <= 0 || pos + pictureLength > data.length) return null;
  return Uint8List.sublistView(data, pos, pos + pictureLength);
}

void _parseVorbisComment(Uint8List data, int start, _Meta meta) {
  var pos = start;
  if (pos + 4 > data.length) return;
  final vendorLength = _u32le(data, pos);
  if (vendorLength < 0 || vendorLength > data.length) return;
  pos += 4 + vendorLength;
  if (pos + 4 > data.length) return;
  final count = _u32le(data, pos);
  pos += 4;
  for (var i = 0; i < count && pos + 4 <= data.length; i++) {
    final length = _u32le(data, pos);
    pos += 4;
    if (length < 0 || pos + length > data.length) break;
    final entry = _decodeUtf8(Uint8List.sublistView(data, pos, pos + length));
    pos += length;
    final equals = entry.indexOf('=');
    if (equals <= 0) continue;
    final key = entry.substring(0, equals).toUpperCase();
    final value = entry.substring(equals + 1).trim();
    if (value.isEmpty) continue;
    if (key == 'TITLE') meta.title ??= value;
    if (key == 'ARTIST') meta.artist ??= value;
    if (key == 'METADATA_BLOCK_PICTURE' && meta.artwork == null) {
      try {
        meta.artwork = _flacPicture(base64Decode(value));
      } catch (_) {
        // Повреждённая картинка не должна мешать чтению остальных тегов.
      }
    }
    if (key == 'COVERART' && meta.artwork == null) {
      try {
        final picture = base64Decode(value);
        meta.artwork = picture.isEmpty ? null : picture;
      } catch (_) {
        // То же самое: битые байты просто пропускаем.
      }
    }
  }
}

// WAV -----------------------------------------------------------------

void _parseWav(ByteSource source, _Meta meta) {
  var pos = 12;
  int? byteRate;
  int? dataSize;
  while (pos + 8 <= source.length) {
    final head = source.read(pos, 8);
    if (head.length < 8) break;
    final id = _ascii(head, 0, 4);
    final size = _u32le(head, 4);
    pos += 8;
    if (size < 0) break;
    if (id == 'fmt ' && size >= 12) {
      final fmt = source.read(pos, 12);
      if (fmt.length >= 12) byteRate = _u32le(fmt, 8);
    } else if (id == 'data') {
      dataSize = size;
    } else if (id == 'LIST' && size > 4) {
      final list = source.read(pos, size.clamp(0, 1 << 20));
      if (list.length >= 4 && _ascii(list, 0, 4) == 'INFO') {
        _parseWavInfo(list, 4, meta);
      }
    }
    pos += size + (size & 1);
  }
  if (byteRate != null && byteRate > 0 && dataSize != null && dataSize > 0) {
    meta.duration ??= Duration(microseconds: dataSize * 1000000 ~/ byteRate);
  }
}

void _parseWavInfo(Uint8List data, int start, _Meta meta) {
  var pos = start;
  while (pos + 8 <= data.length) {
    final id = _ascii(data, pos, 4);
    final size = _u32le(data, pos + 4);
    pos += 8;
    if (size < 0 || pos + size > data.length) break;
    if (size > 0) {
      final text = _decodeUtf8(Uint8List.sublistView(data, pos, pos + size));
      if (id == 'INAM') meta.title ??= text;
      if (id == 'IART') meta.artist ??= text;
    }
    pos += size + (size & 1);
  }
}

// Помощники -----------------------------------------------------------

String _ascii(Uint8List data, int start, int length) {
  if (start < 0 || start >= data.length) return '';
  final end = (start + length).clamp(0, data.length);
  return latin1.decode(
    Uint8List.sublistView(data, start, end),
    allowInvalid: true,
  );
}

String _latin1(Uint8List data) => latin1.decode(data, allowInvalid: true);

String _decodeUtf8(Uint8List data) => utf8.decode(data, allowMalformed: true);

int _u32(Uint8List data, int offset) {
  if (offset + 4 > data.length) return 0;
  return (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
}

int _u64(Uint8List data, int offset) {
  if (offset + 8 > data.length) return 0;
  return (_u32(data, offset) << 32) | _u32(data, offset + 4);
}

int _u32le(Uint8List data, int offset) {
  if (offset + 4 > data.length) return 0;
  return data[offset] |
      (data[offset + 1] << 8) |
      (data[offset + 2] << 16) |
      (data[offset + 3] << 24);
}

int _u64le(Uint8List data, int offset) {
  if (offset + 8 > data.length) return 0;
  return _u32le(data, offset) | (_u32le(data, offset + 4) << 32);
}

int _syncSafe(Uint8List data, int offset) {
  if (offset + 4 > data.length) return 0;
  return ((data[offset] & 0x7F) << 21) |
      ((data[offset + 1] & 0x7F) << 14) |
      ((data[offset + 2] & 0x7F) << 7) |
      (data[offset + 3] & 0x7F);
}

Uint8List _deUnsync(Uint8List data) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < data.length; i++) {
    out.addByte(data[i]);
    if (data[i] == 0xFF && i + 1 < data.length && data[i + 1] == 0x00) {
      i++;
    }
  }
  return out.takeBytes();
}
