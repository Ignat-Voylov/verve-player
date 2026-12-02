// Заглушка для платформ без Android: доступ к музыке и эквалайзер
// обрабатываются на стороне Android, здесь всё превращается в no-op.

bool get isAndroidPlatform => false;

Future<bool> ensureMediaAccess() async => false;

Future<void> applyEqualizer(List<double> bands) async {}

Future<void> releaseEqualizer() async {}
