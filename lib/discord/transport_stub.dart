import 'discord_transport.dart';

// Заглушка для платформ без локального канала Discord (web и мобильные):
// интерфейс настроек остаётся, но активность никуда не отправляется.
DiscordTransport? createDiscordTransport() => null;

int discordProcessId() => 0;

bool get discordTransportSupported => false;
