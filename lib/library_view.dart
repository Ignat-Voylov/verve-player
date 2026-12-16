import 'package:flutter/material.dart';

import 'app_settings.dart';
import 'app_theme.dart';
import 'l10n.dart';
import 'library/audio_store.dart' show PickedAudio;
import 'library/playlist.dart';
import 'library_dialogs.dart';
import 'music_library.dart';
import 'playback_controller.dart';
import 'track.dart';
import 'widgets/drop_zone.dart';
import 'widgets/track_list.dart';

// БИБЛИОТЕКА
// Главный экран музыки: папка на диске (или хранилище браузера), свои
// плейлисты и список треков. Файлы можно добавить кнопкой или перетащить
// в окно.
class LibraryView extends StatefulWidget {
  const LibraryView({
    super.key,
    required this.library,
    required this.playback,
    required this.settings,
  });

  final MusicLibrary library;
  final PlaybackController playback;
  final AppSettings settings;

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  String? _playlistId;

  MusicLibrary get _library => widget.library;

  Playlist? get _playlist {
    final id = _playlistId;
    return id == null ? null : _library.playlistById(id);
  }

  Future<void> _add() async {
    final added = await _library.pickAndAdd();
    if (!mounted) return;
    if (added > 0) {
      _toast(L10n.t("Добавлено треков: $added", "Tracks added: $added"));
    } else if (_library.error != null) {
      _toast(_library.error!);
    }
  }

  Future<void> _addDropped(List<PickedAudio> files) async {
    final added = await _library.addPicked(files);
    if (!mounted) return;
    _toast(
      added > 0
          ? L10n.t("Добавлено треков: $added", "Tracks added: $added")
          : L10n.t(
              "Эти файлы уже в библиотеке",
              "These files are already in the library",
            ),
    );
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.surface,
        content: Text(
          message,
          style: TextStyle(color: AppColors.ink, fontSize: 12.5),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _createPlaylist() async {
    final name = await askPlaylistName(context);
    if (name == null || !mounted) return;
    final playlist = _library.createPlaylist(name);
    setState(() => _playlistId = playlist.id);
  }

  Future<void> _renamePlaylist(Playlist playlist) async {
    final name = await askPlaylistName(
      context,
      initial: playlist.name,
      title: L10n.t("Переименовать плейлист", "Rename playlist"),
      confirm: L10n.t("Сохранить", "Save"),
    );
    if (name == null) return;
    _library.renamePlaylist(playlist, name);
  }

  Future<void> _deletePlaylist(Playlist playlist) async {
    final confirmed = await confirmDialog(
      context,
      title: L10n.t("Удалить плейлист?", "Delete playlist?"),
      message: L10n.t(
        "«${playlist.name}» исчезнет. Сами треки останутся в библиотеке.",
        "«${playlist.name}» will be gone. The tracks stay in your library.",
      ),
    );
    if (!confirmed || !mounted) return;
    _library.deletePlaylist(playlist);
    if (_playlistId == playlist.id) setState(() => _playlistId = null);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_library, widget.settings]),
      builder: (context, _) {
        final playlist = _playlist;
        final all = playlist == null
            ? _library.tracks
            : _library.tracksOf(playlist);
        final tracks = _sorted(all);
        return DropZone(
          onFiles: _addDropped,
          child: Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(playlist),
                const SizedBox(height: 12),
                _playlistsBar(playlist),
                const SizedBox(height: 10),
                if (_library.busy)
                  Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: AppColors.purple,
                      backgroundColor: AppColors.border,
                    ),
                  ),
                if (_library.error != null) _errorBar(_library.error!),
                Expanded(
                  child: TrackList(
                    tracks: tracks,
                    playback: widget.playback,
                    library: _library,
                    playlist: playlist,
                    header: _hintCard(playlist),
                    empty: _empty(playlist),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // Порядок строк задаёт и порядок воспроизведения: TrackList передаёт
  // этот же список в playFrom. Сравнение названий — без учёта регистра.
  List<Track> _sorted(List<Track> tracks) {
    final result = List<Track>.of(tracks);
    final mode = widget.settings.trackSort;
    int byName(Track a, Track b) =>
        a.title.toLowerCase().compareTo(b.title.toLowerCase());
    switch (mode) {
      case TrackSort.added:
        result.sort((a, b) {
          final fresh = _library.addedAtOf(b).compareTo(_library.addedAtOf(a));
          return fresh != 0 ? fresh : byName(a, b);
        });
      case TrackSort.alphabet:
        result.sort(byName);
      case TrackSort.duration:
        result.sort((a, b) {
          final left = a.duration ?? Duration.zero;
          final right = b.duration ?? Duration.zero;
          final byLength = left.compareTo(right);
          return byLength != 0 ? byLength : byName(a, b);
        });
    }
    return result;
  }

  Widget _header(Playlist? playlist) {
    final count = playlist == null
        ? _library.tracks.length
        : _library.tracksOf(playlist).length;
    final title = playlist?.name ?? L10n.t("Библиотека", "Library");
    final subtitle = playlist == null
        ? _library.storageDisplay
        : L10n.t(
            "Плейлист · $count трек(ов)",
            "Playlist · ${L10n.tracks(count)}",
          );

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.purple.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                "$count",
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
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              playlist == null
                  ? (_library.supportsFolder
                        ? Icons.folder_outlined
                        : Icons.cloud_outlined)
                  : Icons.queue_music_rounded,
              size: 13,
              color: AppColors.inkDim,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Tooltip(
                message: subtitle,
                waitDuration: const Duration(milliseconds: 600),
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppColors.inkDim, fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ],
    );

    final actions = <Widget>[
      if (playlist != null) ...[
        _HeaderIcon(
          icon: Icons.drive_file_rename_outline_rounded,
          tooltip: L10n.t("Переименовать плейлист", "Rename playlist"),
          onTap: () => _renamePlaylist(playlist),
        ),
        _HeaderIcon(
          icon: Icons.delete_outline_rounded,
          tooltip: L10n.t("Удалить плейлист", "Delete playlist"),
          onTap: () => _deletePlaylist(playlist),
        ),
      ],
      _HeaderIcon(
        icon: Icons.refresh_rounded,
        tooltip: L10n.t("Перечитать папку", "Rescan folder"),
        onTap: _library.busy ? null : _library.refresh,
      ),
      const SizedBox(width: 2),
      _sortButton(),
      const SizedBox(width: 6),
      FilledButton.icon(
        onPressed: _library.busy ? null : _add,
        icon: const Icon(Icons.add_rounded, size: 17),
        label: Text(L10n.t("Добавить музыку", "Add music")),
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.purple,
          foregroundColor: Colors.white,
          disabledBackgroundColor: AppColors.border,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 640) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              titleBlock,
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: titleBlock),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
          ],
        );
      },
    );
  }

  // Кнопка сортировки: раскрывает три варианта и подсвечивает текущий.
  // Выбор хранится в AppSettings, поэтому одинаково работает на ПК и телефоне.
  Widget _sortButton() {
    final settings = widget.settings;
    final current = settings.trackSort;
    return PopupMenuButton<TrackSort>(
      tooltip: L10n.t("Сортировка", "Sorting"),
      color: AppColors.surface,
      position: PopupMenuPosition.under,
      onSelected: settings.setTrackSort,
      itemBuilder: (context) => [
        for (final sort in TrackSort.values)
          PopupMenuItem(
            value: sort,
            height: 40,
            child: Row(
              children: [
                Icon(
                  sort == current ? Icons.check_rounded : Icons.sort_rounded,
                  size: 16,
                  color: sort == current
                      ? AppColors.purpleLight
                      : AppColors.inkDim,
                ),
                const SizedBox(width: 10),
                Text(
                  settings.trackSortLabel(sort),
                  style: TextStyle(
                    color: sort == current
                        ? AppColors.purpleLight
                        : AppColors.ink,
                    fontSize: 12.5,
                    fontWeight: sort == current
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.surface.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sort_rounded, size: 17, color: AppColors.inkDim),
            const SizedBox(width: 6),
            Text(
              settings.trackSortLabel(current),
              style: TextStyle(
                color: AppColors.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _playlistsBar(Playlist? selected) {
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _PlaylistChip(
            label: L10n.t("Все треки", "All tracks"),
            count: _library.tracks.length,
            active: selected == null,
            onTap: () => setState(() => _playlistId = null),
          ),
          for (final playlist in _library.playlists) ...[
            const SizedBox(width: 8),
            _PlaylistChip(
              label: playlist.name,
              count: playlist.trackIds.length,
              active: selected?.id == playlist.id,
              onTap: () => setState(() => _playlistId = playlist.id),
            ),
          ],
          const SizedBox(width: 8),
          _PlaylistChip(
            label: L10n.t("Новый плейлист", "New playlist"),
            icon: Icons.add_rounded,
            onTap: _createPlaylist,
          ),
        ],
      ),
    );
  }

  Widget? _hintCard(Playlist? playlist) {
    if (playlist != null || _library.userTracks.isNotEmpty) return null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 17,
            color: AppColors.purpleLight,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              L10n.t(
                "Пока в библиотеке только встроенные примеры. Перетащите "
                    "свои файлы в окно или нажмите «Добавить музыку».",
                "So far the library only has the built-in samples. Drop your "
                    "own files into the window or press «Add music».",
              ),
              style: TextStyle(
                color: AppColors.inkDim,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _library.busy ? null : _add,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.purpleLight,
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: Text(L10n.t("Добавить", "Add")),
          ),
        ],
      ),
    );
  }

  Widget _errorBar(String message) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.dangerSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.dangerBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: AppColors.danger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: AppColors.dangerInk, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(Playlist? playlist) {
    final inPlaylist = playlist != null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.8),
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.border),
              ),
              child: Icon(
                inPlaylist
                    ? Icons.queue_music_rounded
                    : Icons.library_music_rounded,
                size: 26,
                color: AppColors.purple,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              inPlaylist
                  ? L10n.t("В плейлисте пока пусто", "This playlist is empty")
                  : L10n.t(
                      "Здесь появится музыка",
                      "Your music will appear here",
                    ),
              style: TextStyle(
                color: AppColors.ink,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              inPlaylist
                  ? L10n.t(
                      "Откройте «Все треки» и добавьте их через меню ⋮ у трека.",
                      "Open «All tracks» and add them via the ⋮ menu on a track.",
                    )
                  : L10n.t(
                      "Перетащите файлы в окно или нажмите «Добавить музыку».",
                      "Drop files into the window or press «Add music».",
                    ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.inkDim,
                fontSize: 13,
                height: 1.45,
              ),
            ),
            if (inPlaylist) ...[
              const SizedBox(height: 14),
              TextButton(
                onPressed: () => setState(() => _playlistId = null),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.purpleLight,
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(L10n.t("Показать все треки", "Show all tracks")),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// Кнопка в шапке: круглая, с подсказкой.
class _HeaderIcon extends StatefulWidget {
  const _HeaderIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_HeaderIcon> createState() => _HeaderIconState();
}

class _HeaderIconState extends State<_HeaderIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover && enabled
                  ? AppColors.purple.withValues(alpha: 0.16)
                  : AppColors.surface.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: AppColors.border.withValues(alpha: 0.7),
              ),
            ),
            child: Icon(
              widget.icon,
              size: 18,
              color: enabled
                  ? AppColors.inkDim
                  : AppColors.inkDim.withValues(alpha: 0.4),
            ),
          ),
        ),
      ),
    );
  }
}

// Пилюля плейлиста в горизонтальной ленте.
class _PlaylistChip extends StatefulWidget {
  const _PlaylistChip({
    required this.label,
    required this.onTap,
    this.count,
    this.icon,
    this.active = false,
  });

  final String label;
  final VoidCallback onTap;
  final int? count;
  final IconData? icon;
  final bool active;

  @override
  State<_PlaylistChip> createState() => _PlaylistChipState();
}

class _PlaylistChipState extends State<_PlaylistChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? AppColors.purple.withValues(alpha: 0.2)
                : _hover
                ? AppColors.surface
                : AppColors.surface.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: active
                  ? AppColors.purple.withValues(alpha: 0.75)
                  : AppColors.border.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(
                  widget.icon,
                  size: 15,
                  color: active ? AppColors.purpleLight : AppColors.inkDim,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                widget.label,
                style: TextStyle(
                  color: active ? AppColors.purpleLight : AppColors.ink,
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (widget.count != null) ...[
                const SizedBox(width: 7),
                Text(
                  "${widget.count}",
                  style: TextStyle(
                    color: active
                        ? AppColors.purpleLight.withValues(alpha: 0.8)
                        : AppColors.inkDim,
                    fontSize: 11,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
