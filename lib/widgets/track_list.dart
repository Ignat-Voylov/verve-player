import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../l10n.dart';
import '../library/playlist.dart';
import '../library_dialogs.dart';
import '../music_library.dart';
import '../playback_controller.dart';
import '../track.dart';
import '../track_edit_dialog.dart';
import 'track_cover.dart';

// СПИСОК ТРЕКОВ
// Один и тот же список используется в библиотеке, избранном, поиске и
// плейлистах. Слева — номер или значок воспроизведения, справа — сердце
// и меню действий.
class TrackList extends StatelessWidget {
  const TrackList({
    super.key,
    required this.tracks,
    required this.playback,
    required this.library,
    this.playlist,
    this.empty,
    this.header,
  });

  final List<Track> tracks;
  final PlaybackController playback;
  final MusicLibrary library;

  // Если список — содержимое плейлиста, в меню появляется «Убрать».
  final Playlist? playlist;
  final Widget? empty;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    if (tracks.isEmpty) {
      return empty ?? const SizedBox.shrink();
    }
    return ListView.separated(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      itemCount: tracks.length + (header == null ? 0 : 1),
      separatorBuilder: (context, index) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        if (header != null) {
          if (index == 0) return header!;
          index -= 1;
        }
        final track = tracks[index];
        return _TrackRow(
          track: track,
          index: index,
          tracks: tracks,
          playback: playback,
          library: library,
          playlist: playlist,
        );
      },
    );
  }
}

class _TrackRow extends StatefulWidget {
  const _TrackRow({
    required this.track,
    required this.index,
    required this.tracks,
    required this.playback,
    required this.library,
    this.playlist,
  });

  final Track track;
  final int index;
  final List<Track> tracks;
  final PlaybackController playback;
  final MusicLibrary library;
  final Playlist? playlist;

  @override
  State<_TrackRow> createState() => _TrackRowState();
}

class _TrackRowState extends State<_TrackRow> {
  bool _hover = false;
  // Строка перерисовывается, когда меняется текущий трек или состояние
  // воспроизведения. Позиция трека (она тоже шлёт уведомления) строку не
  // трогает — иначе весь список перестраивался бы несколько раз в секунду.
  String? _lastTrackId;
  bool? _lastPlaying;

  bool get _current => widget.playback.track.id == widget.track.id;

  @override
  void initState() {
    super.initState();
    widget.playback.addListener(_onPlayback);
  }

  @override
  void didUpdateWidget(covariant _TrackRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playback != widget.playback) {
      oldWidget.playback.removeListener(_onPlayback);
      widget.playback.addListener(_onPlayback);
    }
  }

  @override
  void dispose() {
    widget.playback.removeListener(_onPlayback);
    super.dispose();
  }

  void _onPlayback() {
    final id = widget.playback.track.id;
    final playing = widget.playback.isPlaying;
    if (id == _lastTrackId && playing == _lastPlaying) return;
    _lastTrackId = id;
    _lastPlaying = playing;
    if (mounted) setState(() {});
  }

  void _play() {
    if (_current) {
      widget.playback.togglePlay();
      return;
    }
    widget.playback.playFrom(widget.tracks, widget.index);
  }

  Future<void> _openPlaylistPicker() async {
    final library = widget.library;
    final target = await showDialog<Playlist>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) =>
          _PlaylistPickerDialog(library: library, track: widget.track),
    );
    if (target == null || !mounted) return;
    final added = library.addToPlaylist(target, widget.track);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.surface,
        content: Text(
          added
              ? L10n.t(
                  "«${widget.track.title}» добавлен в «${target.name}»",
                  "«${widget.track.title}» added to «${target.name}»",
                )
              : L10n.t(
                  "Трек уже есть в «${target.name}»",
                  "The track is already in «${target.name}»",
                ),
          style: TextStyle(color: AppColors.ink, fontSize: 12.5),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await confirmDeleteTrack(context, widget.track);
    if (!confirmed || !mounted) return;
    final wasCurrent = _current;
    await widget.library.removeTrack(widget.track);
    if (wasCurrent) {
      widget.playback.playLibrary();
    }
  }

  // Обложка и подписи в одном окне: фото/GIF или встроенная картинка
  // плюс название и автор. Правки сохраняются только по кнопке.
  Future<void> _editTrack() async {
    final track = widget.track;
    final result = await askTrackEdit(context, track: track);
    if (result == null || !mounted) return;
    widget.library.updateTrackInfo(
      track,
      title: result.title,
      artist: result.artist,
    );
    if (result.hasCustomCover) {
      await widget.library.updateTrackCover(
        track,
        fileName: result.coverFileName!,
        bytes: result.coverBytes!,
      );
    } else if (result.hasCoverKey) {
      await widget.library.setCoverKey(track, result.coverKey!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final favorite = widget.library.isFavorite(track);
    final playing = _current && widget.playback.isPlaying;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _play,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _current
                ? AppColors.purple.withValues(alpha: 0.14)
                : _hover
                ? AppColors.purple.withValues(alpha: 0.07)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _current
                  ? AppColors.purple.withValues(alpha: 0.35)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              SizedBox(width: 32, child: _leading(playing)),
              const SizedBox(width: 10),
              // Миниатюра обложки: фото, GIF или встроенная картинка.
              Container(
                width: 42,
                height: 42,
                padding: const EdgeInsets.all(1),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: AppColors.border.withValues(alpha: 0.7),
                  ),
                ),
                child: TrackCover(
                  cover: track.cover,
                  artwork: track.artwork,
                  preferCover: track.customCover,
                  size: 40,
                  radius: 10,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _current
                                  ? AppColors.purpleLight
                                  : AppColors.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (track.duration != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            formatDuration(track.duration!),
                            style: TextStyle(
                              color: AppColors.inkDim,
                              fontSize: 11.5,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.inkDim,
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _RoundIcon(
                icon: favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                active: favorite,
                tooltip: favorite
                    ? L10n.t("Убрать из избранного", "Remove from favorites")
                    : L10n.t("В избранное", "Add to favorites"),
                onTap: () => widget.library.toggleFavorite(track),
              ),
              const SizedBox(width: 2),
              _menu(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _leading(bool playing) {
    if (_current) {
      return Center(
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppColors.purple.withValues(alpha: 0.22),
            shape: BoxShape.circle,
          ),
          child: Icon(
            playing ? Icons.graphic_eq_rounded : Icons.pause_rounded,
            size: 16,
            color: AppColors.purpleLight,
          ),
        ),
      );
    }
    if (_hover) {
      return Center(
        child: Icon(
          Icons.play_arrow_rounded,
          size: 22,
          color: AppColors.purpleLight,
        ),
      );
    }
    return Center(
      child: Text(
        "${widget.index + 1}",
        style: TextStyle(
          color: AppColors.inkDim,
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _menu() {
    final hasPlaylists = widget.library.playlists.isNotEmpty;
    return PopupMenuButton<String>(
      tooltip: L10n.t("Действия", "Actions"),
      color: AppColors.surface,
      position: PopupMenuPosition.under,
      icon: Icon(Icons.more_vert_rounded, size: 18, color: AppColors.inkDim),
      onSelected: (value) {
        switch (value) {
          case 'playlist':
            _openPlaylistPicker();
          case 'edit':
            _editTrack();
          case 'remove':
            final playlist = widget.playlist;
            if (playlist != null) {
              widget.library.removeFromPlaylist(playlist, widget.track);
            }
          case 'delete':
            _delete();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'playlist',
          height: 40,
          child: _menuRow(
            Icons.playlist_add_rounded,
            hasPlaylists
                ? L10n.t("Добавить в плейлист", "Add to playlist")
                : L10n.t("Создать плейлист", "Create playlist"),
          ),
        ),
        PopupMenuItem(
          value: 'edit',
          height: 40,
          child: _menuRow(
            Icons.edit_rounded,
            L10n.t("Редактировать трек", "Edit track"),
          ),
        ),
        if (widget.playlist != null)
          PopupMenuItem(
            value: 'remove',
            height: 40,
            child: _menuRow(
              Icons.playlist_remove_rounded,
              L10n.t("Убрать из плейлиста", "Remove from playlist"),
            ),
          ),
        if (!widget.track.isBuiltIn)
          PopupMenuItem(
            value: 'delete',
            height: 40,
            child: _menuRow(
              Icons.delete_outline_rounded,
              L10n.t("Удалить из библиотеки", "Delete from library"),
              danger: true,
            ),
          ),
      ],
    );
  }

  Widget _menuRow(IconData icon, String label, {bool danger = false}) {
    final color = danger ? AppColors.danger : AppColors.ink;
    return Row(
      children: [
        Icon(icon, size: 16, color: danger ? color : AppColors.purpleLight),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(color: color, fontSize: 12.5)),
      ],
    );
  }
}

class _RoundIcon extends StatefulWidget {
  const _RoundIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  State<_RoundIcon> createState() => _RoundIconState();
}

class _RoundIconState extends State<_RoundIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hover
                  ? AppColors.purple.withValues(alpha: 0.16)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.icon,
              size: 17,
              color: widget.active ? AppColors.purpleLight : AppColors.inkDim,
            ),
          ),
        ),
      ),
    );
  }
}

// Выбор плейлиста для трека: список с галочками и кнопка создания.
class _PlaylistPickerDialog extends StatelessWidget {
  const _PlaylistPickerDialog({required this.library, required this.track});

  final MusicLibrary library;
  final Track track;

  Future<void> _create(BuildContext context) async {
    final name = await askPlaylistName(context);
    if (name == null || !context.mounted) return;
    final playlist = library.createPlaylist(name);
    Navigator.of(context).pop(playlist);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                L10n.t("Добавить в плейлист", "Add to playlist"),
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: AppColors.inkDim, fontSize: 12),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: ListenableBuilder(
                  listenable: library,
                  builder: (context, _) {
                    final playlists = library.playlists;
                    if (playlists.isEmpty) {
                      return Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Text(
                          L10n.t(
                            "Плейлистов пока нет — создайте первый.",
                            "No playlists yet — create the first one.",
                          ),
                          style: TextStyle(
                            color: AppColors.inkDim,
                            fontSize: 12.5,
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      shrinkWrap: true,
                      itemCount: playlists.length,
                      itemBuilder: (context, index) {
                        final playlist = playlists[index];
                        final inside = playlist.contains(track.id);
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          leading: Icon(
                            inside
                                ? Icons.check_circle_rounded
                                : Icons.queue_music_rounded,
                            size: 18,
                            color: inside
                                ? AppColors.purpleLight
                                : AppColors.inkDim,
                          ),
                          title: Text(
                            playlist.name,
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 13.5,
                            ),
                          ),
                          subtitle: Text(
                            L10n.tracks(playlist.trackIds.length),
                            style: TextStyle(
                              color: AppColors.inkDim,
                              fontSize: 11,
                            ),
                          ),
                          onTap: () => Navigator.of(context).pop(playlist),
                        );
                      },
                    );
                  },
                ),
              ),
              Divider(color: AppColors.border, height: 18),
              TextButton.icon(
                onPressed: () => _create(context),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: Text(L10n.t("Новый плейлист", "New playlist")),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.purpleLight,
                  alignment: Alignment.centerLeft,
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
