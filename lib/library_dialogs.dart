import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'l10n.dart';
import 'track.dart';
import 'widgets/track_cover.dart';

// ДИАЛОГИ БИБЛИОТЕКИ
// Небольшие окна для плейлистов и удаления. Все оформлены так же, как
// остальные диалоги приложения: тёмная карточка с фиолетовой рамкой.

Future<String?> askPlaylistName(
  BuildContext context, {
  String? initial,
  String? title,
  String? confirm,
}) {
  // Подписи по умолчанию берём на текущем языке: значение параметра по
  // умолчанию должно быть const, поэтому здесь, а не в сигнатуре.
  final heading = title ?? L10n.t("Новый плейлист", "New playlist");
  final confirmLabel = confirm ?? L10n.t("Создать", "Create");
  final controller = TextEditingController(text: initial ?? "");
  return showDialog<String>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (context) => Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.queue_music_rounded,
                    size: 19,
                    color: AppColors.purpleLight,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      heading,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                autofocus: true,
                style: TextStyle(color: AppColors.ink, fontSize: 14),
                cursorColor: AppColors.purpleLight,
                onSubmitted: (value) =>
                    Navigator.of(context)
                        .pop(value.trim().isEmpty ? null : value.trim()),
                decoration: InputDecoration(
                  hintText: L10n.t("Название плейлиста", "Playlist name"),
                  hintStyle: TextStyle(color: AppColors.inkDim, fontSize: 13),
                  filled: true,
                  fillColor: AppColors.background.withValues(alpha: 0.6),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: AppColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: AppColors.purple),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.inkDim,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(L10n.t("Отмена", "Cancel")),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () {
                      final value = controller.text.trim();
                      Navigator.of(context).pop(value.isEmpty ? null : value);
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.purple,
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  ).whenComplete(controller.dispose);
}

// Ручная правка: в имени файла автор и название иногда стоят наоборот,
// а тегов нет. Пустое поле — «взять из файла».
Future<({String title, String artist})?> askTrackInfo(
  BuildContext context, {
  required String title,
  required String artist,
}) {
  final titleController = TextEditingController(text: title);
  final artistController = TextEditingController(text: artist);

  InputDecoration decoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: AppColors.inkDim, fontSize: 13),
    filled: true,
    fillColor: AppColors.background.withValues(alpha: 0.6),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AppColors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: AppColors.purple),
    ),
  );

  void submit(BuildContext context) {
    Navigator.of(context).pop((
      title: titleController.text.trim(),
      artist: artistController.text.trim(),
    ));
  }

  return showDialog<({String title, String artist})>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (context) => Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.edit_rounded,
                    size: 19,
                    color: AppColors.purpleLight,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      L10n.t("Название и автор", "Title and artist"),
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: titleController,
                autofocus: true,
                style: TextStyle(color: AppColors.ink, fontSize: 14),
                cursorColor: AppColors.purpleLight,
                textInputAction: TextInputAction.next,
                decoration: decoration(L10n.t("Название трека", "Track title")),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: artistController,
                style: TextStyle(color: AppColors.ink, fontSize: 14),
                cursorColor: AppColors.purpleLight,
                onSubmitted: (_) => submit(context),
                decoration: decoration(L10n.t("Автор", "Artist")),
              ),
              const SizedBox(height: 8),
              Text(
                L10n.t(
                  "Пустое поле — значение из файла. Правка хранится отдельно, "
                      "сам файл не меняется.",
                  "An empty field means the value from the file. The edit is "
                      "stored separately, the file itself is unchanged.",
                ),
                style: TextStyle(
                  color: AppColors.inkDim,
                  fontSize: 11.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.inkDim,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(L10n.t("Отмена", "Cancel")),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () => submit(context),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.purple,
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: Text(L10n.t("Сохранить", "Save")),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  ).whenComplete(() {
    titleController.dispose();
    artistController.dispose();
  });
}

// ВЫБОР ОБЛОЖКИ
// Пользователь может взять фото или GIF. Картинка показывается сразу,
// а сохраняется только по кнопке: аудиофайл при этом не меняется.
class TrackCoverChoice {
  const TrackCoverChoice.picked({required this.bytes, required this.fileName})
    : random = false;

  const TrackCoverChoice.random()
    : bytes = null,
      fileName = null,
      random = true;

  final Uint8List? bytes;
  final String? fileName;
  final bool random;
}

Future<TrackCoverChoice?> askTrackCover(
  BuildContext context, {
  required String? currentCover,
}) {
  Uint8List? pickedBytes;
  String? pickedName;
  String? error;
  // Своя картинка (файл или data-ссылка) против встроенной.
  final hasCustomCover =
      currentCover != null && !currentCover.startsWith('asset:');

  return showDialog<TrackCoverChoice>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        Future<void> pickFile() async {
          try {
            final files = await FilePicker.pickFiles(
              dialogTitle: L10n.t("Выбрать обложку", "Choose a cover"),
              type: FileType.custom,
              allowedExtensions: const [
                'png',
                'jpg',
                'jpeg',
                'gif',
                'webp',
                'bmp',
              ],
            );
            if (files.isEmpty) return;
            final file = files.first;
            final bytes = await file.readAsBytes();
            if (bytes.isEmpty) {
              if (context.mounted) {
                setState(() {
                  error = L10n.t(
                    "Файл пустой или недоступен",
                    "The file is empty or unavailable",
                  );
                });
              }
              return;
            }
            if (bytes.length > 20 * 1024 * 1024) {
              if (context.mounted) {
                setState(() {
                  error = L10n.t(
                    "Картинка больше 20 МБ — выберите файл поменьше",
                    "The image is over 20 MB — choose a smaller file",
                  );
                });
              }
              return;
            }
            if (context.mounted) {
              setState(() {
                pickedBytes = bytes;
                pickedName = file.name;
                error = null;
              });
            }
          } catch (_) {
            if (context.mounted) {
              setState(() {
                error = L10n.t(
                  "Не удалось открыть файл",
                  "Could not open the file",
                );
              });
            }
          }
        }

        return Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: AppColors.border),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.image_outlined,
                        size: 19,
                        color: AppColors.purpleLight,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          L10n.t("Обложка трека", "Track cover"),
                          style: TextStyle(
                            color: AppColors.ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: pickedBytes != null
                          ? Image.memory(
                              pickedBytes!,
                              width: 160,
                              height: 160,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (context, error, stack) =>
                                  Container(
                                    width: 160,
                                    height: 160,
                                    color: AppColors.background,
                                    alignment: Alignment.center,
                                    child: Icon(
                                      Icons.broken_image_outlined,
                                      size: 42,
                                      color: AppColors.inkDim,
                                    ),
                                  ),
                            )
                          : TrackCover(
                              cover: currentCover,
                              size: 160,
                              radius: 0,
                              fallbackIconSize: 46,
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    pickedName ??
                        (hasCustomCover
                            ? L10n.t(
                                "Сейчас: своя обложка",
                                "Current: custom cover",
                              )
                            : L10n.t(
                                "Сейчас: встроенная обложка",
                                "Current: built-in cover",
                              )),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.inkDim, fontSize: 11.5),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: pickFile,
                        icon: const Icon(
                          Icons.photo_library_outlined,
                          size: 16,
                        ),
                        label: Text(L10n.t("Фото или GIF", "Photo or GIF")),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.ink,
                          side: BorderSide(color: AppColors.border),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () =>
                            Navigator.of(dialogContext)
                                .pop(const TrackCoverChoice.random()),
                        icon: const Icon(Icons.casino_outlined, size: 16),
                        label: Text(L10n.t("Случайная", "Random")),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.purpleLight,
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.danger, fontSize: 11.5),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    L10n.t(
                      "Обложка хранится отдельно, аудиофайл не меняется.",
                      "The cover is stored separately; the audio file is "
                          "unchanged.",
                    ),
                    style: TextStyle(
                      color: AppColors.inkDim,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.inkDim,
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: Text(L10n.t("Отмена", "Cancel")),
                      ),
                      const SizedBox(width: 6),
                      FilledButton(
                        onPressed: pickedBytes == null
                            ? null
                            : () => Navigator.of(dialogContext).pop(
                                TrackCoverChoice.picked(
                                  bytes: pickedBytes!,
                                  fileName: pickedName ?? "cover.png",
                                ),
                              ),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.purple,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: AppColors.purple.withValues(
                            alpha: 0.35,
                          ),
                          disabledForegroundColor: Colors.white70,
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Text(L10n.t("Сохранить", "Save")),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String? confirm,
  String? cancel,
  bool danger = true,
}) async {
  final confirmLabel = confirm ?? L10n.t("Удалить", "Delete");
  final cancelLabel = cancel ?? L10n.t("Отмена", "Cancel");
  final result = await showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (context) => Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 18, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                style: TextStyle(
                  color: AppColors.inkDim,
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.inkDim,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(cancelLabel),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    style: FilledButton.styleFrom(
                      backgroundColor: danger
                          ? const Color(0xFFB3261E)
                          : AppColors.purple,
                      foregroundColor: Colors.white,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return result ?? false;
}

Future<bool> confirmDeleteTrack(BuildContext context, Track track) {
  // В браузере файла на диске нет, поэтому и предупреждение другое.
  final message = track.origin == TrackOrigin.blob
      ? L10n.t(
          "«${track.title}» будет удалён из библиотеки и из хранилища браузера.",
          "«${track.title}» will be removed from the library and from "
              "browser storage.",
        )
      : L10n.t(
          "«${track.title}» будет удалён из библиотеки, а файл — с диска. "
              "Вернуть его можно только из резервной копии.",
          "«${track.title}» will be removed from the library and the file "
              "from disk. You can only get it back from a backup.",
        );
  return confirmDialog(
    context,
    title: L10n.t("Удалить трек?", "Delete track?"),
    message: message,
    confirm: L10n.t("Удалить", "Delete"),
  );
}
