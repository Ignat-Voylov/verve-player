import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import '../app_theme.dart';
import '../l10n.dart';
import '../library/audio_store.dart';

// Перетаскивание файлов из проводника в окно браузера. Слушаем документ
// целиком, поэтому бросить музыку можно в любом месте вкладки.
class DropZone extends StatefulWidget {
  const DropZone({
    super.key,
    required this.child,
    required this.onFiles,
    this.hint,
  });

  final Widget child;
  final ValueChanged<List<PickedAudio>> onFiles;

  // Подпись можно переопределить; null — стандартная, на языке интерфейса.
  final String? hint;

  @override
  State<DropZone> createState() => _DropZoneState();
}

class _DropZoneState extends State<DropZone> {
  bool _active = false;
  int _depth = 0;

  late final JSFunction _enter = ((web.Event event) {
    if (!_hasFiles(event)) return;
    event.preventDefault();
    _depth++;
    _setActive(true);
  }).toJS;

  late final JSFunction _over = ((web.Event event) {
    if (!_hasFiles(event)) return;
    event.preventDefault();
    _setActive(true);
  }).toJS;

  late final JSFunction _leave = ((web.Event event) {
    if (!_hasFiles(event)) return;
    _depth = _depth > 0 ? _depth - 1 : 0;
    if (_depth == 0) _setActive(false);
  }).toJS;

  late final JSFunction _drop = ((web.Event event) {
    if (!_hasFiles(event)) return;
    event.preventDefault();
    _depth = 0;
    _setActive(false);
    _readFiles(event as web.DragEvent);
  }).toJS;

  @override
  void initState() {
    super.initState();
    web.document.addEventListener('dragenter', _enter);
    web.document.addEventListener('dragover', _over);
    web.document.addEventListener('dragleave', _leave);
    web.document.addEventListener('drop', _drop);
  }

  @override
  void dispose() {
    web.document.removeEventListener('dragenter', _enter);
    web.document.removeEventListener('dragover', _over);
    web.document.removeEventListener('dragleave', _leave);
    web.document.removeEventListener('drop', _drop);
    super.dispose();
  }

  bool _hasFiles(web.Event event) {
    final transfer = (event as web.DragEvent).dataTransfer;
    if (transfer == null) return false;
    return transfer.types.toDart.any((type) => type.toDart == 'Files');
  }

  void _setActive(bool value) {
    if (!mounted || _active == value) return;
    setState(() => _active = value);
  }

  Future<void> _readFiles(web.DragEvent event) async {
    final list = event.dataTransfer?.files;
    if (list == null) return;
    final picked = <PickedAudio>[];
    for (var i = 0; i < list.length; i++) {
      final file = list.item(i);
      if (file == null || !isAudioFile(file.name)) continue;
      final buffer = await file.arrayBuffer().toDart;
      picked.add(
        PickedAudio(name: file.name, bytes: buffer.toDart.asUint8List()),
      );
    }
    if (picked.isEmpty || !mounted) return;
    widget.onFiles(picked);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_active)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.background.withValues(alpha: 0.86),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.purple.withValues(alpha: 0.8),
                    width: 2,
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: AppColors.purple.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.purple.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Icon(
                          Icons.library_music_rounded,
                          size: 30,
                          color: AppColors.purpleLight,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        widget.hint ??
                            L10n.t(
                              "Отпустите файлы, чтобы добавить музыку",
                              "Drop files to add music",
                            ),
                        style: TextStyle(
                          color: AppColors.ink,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        "MP3, WAV, M4A, AAC, FLAC, OGG, OPUS",
                        style: TextStyle(
                          color: AppColors.inkDim,
                          fontSize: 12,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
