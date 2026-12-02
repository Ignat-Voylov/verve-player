// КАДР DISCORD IPC
// Discord общается по локальному каналу кадрами: 4 байта опкода, 4 байта
// длины (оба little-endian) и JSON-полезная нагрузка.
class DiscordFrame {
  const DiscordFrame(this.opcode, this.payload);

  final int opcode;
  final Map<String, Object?> payload;
}

// ТРАНСПОРТ DISCORD
// Абстракция над локальным каналом. Реализация есть только для Windows:
// на остальных платформах фабрика возвращает null, и приложение просто
// не показывает активность.
abstract class DiscordTransport {
  // Открывает первый свободный канал discord-ipc-N.
  void open();

  // Отправляет кадр. Бросает исключение, если канал уже закрыт.
  void send(int opcode, Map<String, Object?> payload);

  // Забирает все готовые кадры, ничего не блокируя.
  List<DiscordFrame> poll();

  void close();

  bool get isOpen;
}
