// Мост к Android: доступ к музыке на телефоне и системный эквалайзер.
// На вебе и настольных платформах подключается заглушка.
export 'android_bridge_stub.dart'
    if (dart.library.io) 'android_bridge_io.dart';
