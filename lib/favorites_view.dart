import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'l10n.dart';
import 'music_library.dart';
import 'playback_controller.dart';
import 'widgets/empty_state.dart';
import 'widgets/track_list.dart';

// ИЗБРАННОЕ
// Треки, отмеченные сердцем. Порядок — как в библиотеке, поэтому список
// не прыгает, если добавить ещё один любимый трек.
class FavoritesView extends StatelessWidget {
  const FavoritesView({
    super.key,
    required this.library,
    required this.playback,
  });

  final MusicLibrary library;
  final PlaybackController playback;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: library,
      builder: (context, _) {
        final tracks = library.favoriteTracks;
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    L10n.t("Избранное", "Favorites"),
                    style: TextStyle(
                      color: AppColors.ink,
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.purple.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      "${tracks.length}",
                      style: TextStyle(
                        color: AppColors.purpleLight,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                L10n.t(
                  "Треки, отмеченные сердцем в библиотеке",
                  "Tracks marked with a heart in your library",
                ),
                style: TextStyle(color: AppColors.inkDim, fontSize: 12),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: TrackList(
                  tracks: tracks,
                  playback: playback,
                  library: library,
                  empty: EmptyState(
                    icon: Icons.favorite_border_rounded,
                    title: L10n.t("Пока ничего нет", "Nothing here yet"),
                    message: L10n.t(
                      "Нажмите на сердце рядом с треком в библиотеке — "
                          "он появится здесь.",
                      "Tap the heart next to a track in your library — "
                          "it will show up here.",
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
