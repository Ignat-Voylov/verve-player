import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../library/cover_store.dart';

// ОБЛОЖКА ТРЕКА
// Одна картинка на все места интерфейса: мини-плеер, полный плеер, диалог
// выбора обложки. Поддерживает PNG/JPEG/WebP и анимированные GIF.
class TrackCover extends StatelessWidget {
  const TrackCover({
    super.key,
    required this.cover,
    this.artwork,
    this.size,
    this.width,
    this.height,
    this.radius = 16,
    this.fit = BoxFit.cover,
    this.fallbackIconSize = 32,
    this.preferCover = false,
  });

  // Ключ обложки (asset:/file:/data:). null — встроенная картинка.
  final String? cover;

  // Байты обложки из ID3/FLAC/MP4. Если они есть и пользователь не выбрал
  // свою картинку, она важнее случайной встроенной.
  final Uint8List? artwork;

  // Своя (или явно выбранная) обложка важнее встроенной в файл. Так правка
  // обложки в редакторе действительно меняет картинку.
  final bool preferCover;
  final double? size;
  final double? width;
  final double? height;
  final double radius;
  final BoxFit fit;
  final double fallbackIconSize;

  @override
  Widget build(BuildContext context) {
    final embedded = artwork;
    final hasEmbedded = embedded != null && embedded.isNotEmpty;
    final chosen = coverStore.provider(cover ?? defaultCoverFallback);
    // Не сжимаем картинку через ResizeImage: на некоторых видеокартах
    // уменьшенные обложки рисовались цветными полосами. Полноразмерные
    // картинки кэш Flutter всё равно ограничивает по памяти.
    final provider = preferCover && chosen != null
        ? chosen
        : hasEmbedded
        ? MemoryImage(embedded)
        : chosen;
    final w = width ?? size;
    final h = height ?? size;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: w,
        height: h,
        child: provider == null
            ? _fallback()
            : Image(
                image: provider,
                width: w,
                height: h,
                fit: fit,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (context, error, stack) => _fallback(),
              ),
      ),
    );
  }

  Widget _fallback() => Container(
    color: AppColors.surface,
    alignment: Alignment.center,
    child: Icon(
      Icons.music_note_rounded,
      size: fallbackIconSize,
      color: AppColors.purple,
    ),
  );
}
