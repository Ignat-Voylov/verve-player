import 'package:flutter/material.dart';

import '../skins.dart';

// Иконка из скина: картинка с фиксированным именем файла. Если файла нет
// ни в папке скина, ни во встроенном наборе — рисуем обычную Material-иконку.
// Белые иконки перекрашиваются в нужный цвет; скины с "tintIcons": false
// показываются как нарисованы.
class SkinIcon extends StatelessWidget {
  const SkinIcon({
    super.key,
    required this.file,
    required this.size,
    required this.color,
    this.fallback,
  });

  final String file;
  final double size;
  final Color color;
  final IconData? fallback;

  @override
  Widget build(BuildContext context) {
    final manager = SkinManager.instance;
    final provider = manager.provider(file);
    if (provider == null) {
      return Icon(fallback ?? Icons.circle, size: size, color: color);
    }
    final tint = manager.tintIcons;
    return Image(
      image: provider,
      width: size,
      height: size,
      fit: BoxFit.contain,
      color: tint ? color : null,
      colorBlendMode: tint ? BlendMode.srcIn : null,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stack) =>
          Icon(fallback ?? Icons.circle, size: size, color: color),
    );
  }
}
