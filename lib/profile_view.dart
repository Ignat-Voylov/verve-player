import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'l10n.dart';
import 'music_library.dart';
import 'playback_controller.dart';

// ПРОФИЛЬ
// Небольшая сводка: сколько музыки, избранного и плейлистов, где лежат
// файлы и что играет прямо сейчас.
class ProfileView extends StatelessWidget {
  const ProfileView({super.key, required this.library, required this.playback});

  final MusicLibrary library;
  final PlaybackController playback;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.t("Профиль", "Profile"),
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                L10n.t(
                  "Локальная коллекция — без аккаунта и облака",
                  "A local collection — no account, no cloud",
                ),
                style: TextStyle(color: AppColors.inkDim, fontSize: 12),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _Stat(
                    icon: Icons.library_music_rounded,
                    value: "${library.userTracks.length}",
                    label: L10n.t("своих треков", "your tracks"),
                  ),
                  _Stat(
                    icon: Icons.favorite_rounded,
                    value: "${library.favoriteCount}",
                    label: L10n.t("в избранном", "in favorites"),
                  ),
                  _Stat(
                    icon: Icons.queue_music_rounded,
                    value: "${library.playlists.length}",
                    label: L10n.t("плейлистов", "playlists"),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _Card(
                title: L10n.t("Хранилище", "Storage"),
                icon: library.scansDevice
                    ? Icons.phone_android_rounded
                    : library.supportsFolder
                    ? Icons.folder_outlined
                    : Icons.cloud_outlined,
                value: library.storageDisplay,
                hint: library.scansDevice
                    ? L10n.t(
                        "Треки из Download и Music подхватываются автоматически.",
                        "Tracks from Download and Music are picked up automatically.",
                      )
                    : library.supportsFolder
                    ? L10n.t(
                        "Путь можно сменить в настройках, раздел «Музыка».",
                        "You can change the path in Settings, Music section.",
                      )
                    : L10n.t(
                        "В браузере файлы хранятся внутри приложения "
                            "(IndexedDB) и переживают перезагрузку страницы.",
                        "In the browser files live inside the app "
                            "(IndexedDB) and survive a page reload.",
                      ),
              ),
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: playback,
                builder: (context, _) {
                  final track = playback.track;
                  return _Card(
                    title: L10n.t("Сейчас в плеере", "Now playing"),
                    icon: playback.isPlaying
                        ? Icons.graphic_eq_rounded
                        : Icons.pause_rounded,
                    value: track.title,
                    hint: "${track.artist} · ${playback.statusText}",
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 168,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.purpleLight),
          const SizedBox(height: 12),
          Text(
            value,
            style: TextStyle(
              color: AppColors.ink,
              fontSize: 24,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(color: AppColors.inkDim, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.icon,
    required this.value,
    required this.hint,
  });

  final String title;
  final IconData icon;
  final String value;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.55)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: AppColors.purpleLight),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 11,
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hint,
                  style: TextStyle(
                    color: AppColors.inkDim,
                    fontSize: 11.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
