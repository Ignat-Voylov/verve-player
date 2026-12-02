import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'l10n.dart';
import 'library/cover_store.dart';
import 'track.dart';
import 'widgets/track_cover.dart';

// РЕДАКТОР ТРЕКА
// Одно окно на обложку и подписи: раньше это были два отдельных диалога
// («Обложка» и «Название и автор»), теперь всё меняется в одном месте.
// Аудиофайл не трогаем: обложка и правки хранятся в настройках Verve.
class TrackEditResult {
  const TrackEditResult({
    required this.title,
    required this.artist,
    this.coverBytes,
    this.coverFileName,
    this.coverKey,
  });

  final String title;
  final String artist;

  // Своя картинка (фото или GIF).
  final Uint8List? coverBytes;
  final String? coverFileName;

  // Выбранная встроенная обложка (например, «Случайная»).
  final String? coverKey;

  bool get hasCustomCover => coverBytes != null && coverFileName != null;
  bool get hasCoverKey => coverKey != null;
}

Future<TrackEditResult?> askTrackEdit(
  BuildContext context, {
  required Track track,
}) async {
  final titleController = TextEditingController(text: track.title);
  final artistController = TextEditingController(text: track.artist);

  Uint8List? pickedBytes;
  String? pickedName;
  String? previewCover = track.cover;
  // Пока пользователь ничего не выбрал, показываем родную обложку из файла
  // (если она есть), а не случайную встроенную.
  Uint8List? previewArtwork = track.customCover ? null : track.artwork;
  String? error;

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

  final result = await showDialog<TrackEditResult>(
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
            if (!context.mounted) return;
            if (bytes.isEmpty) {
              setState(() {
                error = L10n.t(
                  "Файл пустой или недоступен",
                  "The file is empty or unavailable",
                );
              });
              return;
            }
            if (bytes.length > 20 * 1024 * 1024) {
              setState(() {
                error = L10n.t(
                  "Картинка больше 20 МБ — выберите файл поменьше",
                  "The image is over 20 MB — choose a smaller file",
                );
              });
              return;
            }
            setState(() {
              pickedBytes = bytes;
              pickedName = file.name;
              previewArtwork = null;
              error = null;
            });
          } catch (_) {
            if (!context.mounted) return;
            setState(() {
              error = L10n.t(
                "Не удалось открыть файл",
                "Could not open the file",
              );
            });
          }
        }

        void randomize() {
          setState(() {
            previewCover = pickRandomCoverKey(except: previewCover);
            pickedBytes = null;
            pickedName = null;
            previewArtwork = null;
            error = null;
          });
        }

        void submit() {
          final coverChanged =
              pickedBytes == null && previewCover != track.cover;
          Navigator.of(dialogContext).pop(
            TrackEditResult(
              title: titleController.text.trim(),
              artist: artistController.text.trim(),
              coverBytes: pickedBytes,
              coverFileName: pickedBytes == null
                  ? null
                  : pickedName ?? "cover.png",
              coverKey: coverChanged ? previewCover : null,
            ),
          );
        }

        final caption = pickedBytes != null
            ? (pickedName ?? L10n.t("Новая обложка", "New cover"))
            : previewArtwork != null
            ? L10n.t("Обложка из файла", "Cover from the file")
            : previewCover != track.cover
            ? L10n.t("Новая встроенная обложка", "New built-in cover")
            : L10n.t("Текущая обложка", "Current cover");

        return Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: AppColors.border),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 19,
                          color: AppColors.purpleLight,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            L10n.t("Редактировать трек", "Edit track"),
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      track.fileName ?? track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.inkDim, fontSize: 11.5),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: pickedBytes != null
                              ? Image.memory(
                                  pickedBytes!,
                                  width: 168,
                                  height: 168,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (context, error, stack) =>
                                      _brokenCover(),
                                )
                              : TrackCover(
                                  cover: previewCover,
                                  artwork: previewArtwork,
                                  preferCover: previewArtwork == null,
                                  size: 168,
                                  radius: 18,
                                  fallbackIconSize: 48,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      caption,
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
                          onPressed: randomize,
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
                      const SizedBox(height: 6),
                      Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.danger,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    TextField(
                      controller: titleController,
                      autofocus: true,
                      style: TextStyle(color: AppColors.ink, fontSize: 14),
                      cursorColor: AppColors.purpleLight,
                      textInputAction: TextInputAction.next,
                      decoration: decoration(
                        L10n.t("Название трека", "Track title"),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: artistController,
                      style: TextStyle(color: AppColors.ink, fontSize: 14),
                      cursorColor: AppColors.purpleLight,
                      onSubmitted: (_) => submit(),
                      decoration: decoration(L10n.t("Автор", "Artist")),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      L10n.t(
                        "Пустое поле — значение из файла. Обложка и подписи "
                            "хранятся в Verve, аудиофайл не меняется.",
                        "An empty field means the value from the file. The "
                            "cover and titles are stored in Verve; the audio "
                            "file is unchanged.",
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
                          onPressed: submit,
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
        );
      },
    ),
  );

  titleController.dispose();
  artistController.dispose();
  return result;
}

Widget _brokenCover() => Container(
  width: 168,
  height: 168,
  color: AppColors.background,
  alignment: Alignment.center,
  child: Icon(Icons.broken_image_outlined, size: 44, color: AppColors.inkDim),
);
