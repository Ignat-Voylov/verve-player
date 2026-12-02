// Данные одной папки скина, прочитанные с диска. Общая модель для
// настольной и веб-версии: веб-версия просто не находит папок.
class SkinFolderData {
  const SkinFolderData({
    required this.path,
    required this.folder,
    required this.manifest,
    required this.files,
  });

  // Полный путь к папке скина.
  final String path;

  // Имя папки — оно же запасное имя скина.
  final String folder;

  // Содержимое skin.json; пустая карта, если файла нет или он битый.
  final Map<String, dynamic> manifest;

  // Какие файлы из фиксированного набора реально лежат в папке.
  final Set<String> files;
}
