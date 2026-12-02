import 'package:flutter/material.dart';

import '../library/audio_store.dart';

// Заглушка: на платформах без браузерных событий перетаскивание не ловим.
class DropZone extends StatelessWidget {
  const DropZone({
    super.key,
    required this.child,
    required this.onFiles,
    this.hint,
  });

  final Widget child;
  final ValueChanged<List<PickedAudio>> onFiles;

  // На этих платформах подсказка не показывается, но поле остаётся, чтобы
  // вызовы совпадали с веб-версией.
  final String? hint;

  @override
  Widget build(BuildContext context) => child;
}
