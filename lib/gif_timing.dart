import 'dart:typed_data';

// ДЛИТЕЛЬНОСТЬ GIF-АНИМАЦИИ
// Заставка на Windows показывает GIF-логотип, потому что видео там не
// поддерживается. Чтобы анимация не обрывалась на середине, считаем сумму
// задержек всех кадров и держим заставку ровно один проход.
//
// Разбираем только структуру GIF: заголовок, таблицу цветов, блоки
// расширений и кадров. Сами картинки не декодируются.
Duration? gifPlaybackDuration(Uint8List bytes) {
  if (bytes.length < 13) return null;
  // "GIF"
  if (bytes[0] != 0x47 || bytes[1] != 0x49 || bytes[2] != 0x46) return null;

  // Байт 10 — упакованное поле экрана: старший бит включает глобальную
  // таблицу цветов, младшие три бита задают её размер.
  final screenPacked = bytes[10];
  var offset = 13;
  if (screenPacked & 0x80 != 0) {
    offset += 3 * (2 << (screenPacked & 0x07));
  }

  var totalMs = 0;
  var frames = 0;
  while (offset < bytes.length) {
    final block = bytes[offset++];
    if (block == 0x3B) break; // конец файла
    if (block == 0x21) {
      // Блок расширения. Нас интересует Graphic Control Extension (0xF9):
      // в нём лежит задержка кадра в сотых долях секунды.
      if (offset >= bytes.length) break;
      final label = bytes[offset++];
      if (label == 0xF9 && offset < bytes.length) {
        final size = bytes[offset];
        if (size >= 4 && offset + size < bytes.length) {
          final delay = bytes[offset + 2] | (bytes[offset + 3] << 8);
          totalMs += delay * 10;
          frames++;
        }
      }
      offset = _skipSubBlocks(bytes, offset);
    } else if (block == 0x2C) {
      // Кадр: 9 байт описания, необязательная локальная таблица цветов,
      // затем сжатые данные, разбитые на подблоки.
      if (offset + 9 > bytes.length) break;
      final imagePacked = bytes[offset + 8];
      offset += 9;
      if (imagePacked & 0x80 != 0) {
        offset += 3 * (2 << (imagePacked & 0x07));
      }
      offset++; // минимальный размер LZW-кода
      offset = _skipSubBlocks(bytes, offset);
    } else {
      break; // неизвестный блок — дальше разбирать нечего
    }
  }

  if (frames == 0 || totalMs <= 0) return null;
  return Duration(milliseconds: totalMs);
}

// Подблоки GIF — цепочка «размер (1 байт) + данные», закрытая нулём.
int _skipSubBlocks(Uint8List bytes, int start) {
  var offset = start;
  while (offset < bytes.length) {
    final size = bytes[offset++];
    if (size == 0) break;
    offset += size;
  }
  return offset;
}
