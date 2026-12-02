import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'l10n.dart';
import 'music_library.dart';
import 'playback_controller.dart';
import 'widgets/empty_state.dart';
import 'widgets/track_list.dart';

// ПОИСК
// Ищет по названию, исполнителю и имени файла. Результаты играются как
// отдельная очередь: стрелки в плеере листают найденное.
class SearchView extends StatefulWidget {
  const SearchView({super.key, required this.library, required this.playback});

  final MusicLibrary library;
  final PlaybackController playback;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.library,
      builder: (context, _) {
        final query = _query.text;
        final results = widget.library.search(query);
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.t("Поиск", "Search"),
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
                  "По названию, исполнителю или имени файла",
                  "By title, artist or file name",
                ),
                style: TextStyle(color: AppColors.inkDim, fontSize: 12),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                style: TextStyle(color: AppColors.ink, fontSize: 14),
                cursorColor: AppColors.purpleLight,
                decoration: InputDecoration(
                  hintText: L10n.t(
                    "Например, Beck или Dreams",
                    "For example, Beck or Dreams",
                  ),
                  hintStyle: TextStyle(color: AppColors.inkDim, fontSize: 13),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: AppColors.inkDim,
                  ),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: L10n.t("Очистить", "Clear"),
                          onPressed: () {
                            _query.clear();
                            setState(() {});
                          },
                          icon: Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: AppColors.inkDim,
                          ),
                        ),
                  filled: true,
                  fillColor: AppColors.surface.withValues(alpha: 0.5),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: AppColors.border.withValues(alpha: 0.7),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: AppColors.purple),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: query.trim().isEmpty
                    ? EmptyState(
                        icon: Icons.search_rounded,
                        title: L10n.t("Что послушаем?", "What shall we play?"),
                        message: L10n.t(
                          "Начните вводить название или исполнителя — "
                              "результаты появятся сразу.",
                          "Start typing a title or an artist — "
                              "results appear right away.",
                        ),
                      )
                    : results.isEmpty
                    ? EmptyState(
                        icon: Icons.search_off_rounded,
                        title: L10n.t("Ничего не найдено", "Nothing found"),
                        message: L10n.t(
                          "По запросу «${query.trim()}» нет треков. "
                              "Попробуйте другое слово.",
                          "No tracks match «${query.trim()}». "
                              "Try another word.",
                        ),
                      )
                    : TrackList(
                        tracks: results,
                        playback: widget.playback,
                        library: widget.library,
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
