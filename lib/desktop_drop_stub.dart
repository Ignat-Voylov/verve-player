// Заглушка для платформ без нативного приёма файлов.
typedef DroppedPathsCallback = void Function(List<String> paths);

Future<void> attachDesktopDrop(DroppedPathsCallback onDrop) async {}

void detachDesktopDrop() {}
