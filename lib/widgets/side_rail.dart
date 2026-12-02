import 'package:flutter/material.dart';

import '../app_theme.dart';
import '../menu_tab.dart';
import 'skin_icon.dart';

// БОКОВАЯ ПАНЕЛЬ ВКЛАДОК
// Вертикальный ряд кнопок слева, по центру экрана. Активная вкладка чуть
// увеличивается во все стороны, а соседние кнопки отъезжают от неё.
class SideRail extends StatelessWidget {
  const SideRail({super.key, required this.selected, required this.onSelect});

  final MenuTab selected;
  final ValueChanged<MenuTab> onSelect;

  static const double _itemSize = 48;
  static const double _gap = 18; // обычное расстояние между кнопками
  static const double _gapNear = 30; // рядом с активной кнопкой
  static const Duration _duration = Duration(milliseconds: 260);

  @override
  Widget build(BuildContext context) {
    final tabs = MenuTab.values;
    final children = <Widget>[];
    for (var i = 0; i < tabs.length; i++) {
      if (i > 0) {
        // Зазор растёт только рядом с активной вкладкой — так кнопки
        // «расступаются» именно вокруг неё.
        final near = tabs[i - 1] == selected || tabs[i] == selected;
        children.add(
          AnimatedContainer(
            duration: _duration,
            curve: Curves.easeOutCubic,
            height: near ? _gapNear : _gap,
          ),
        );
      }
      final tab = tabs[i];
      children.add(
        _RailButton(
          tab: tab,
          selected: tab == selected,
          size: _itemSize,
          duration: _duration,
          onTap: () => onSelect(tab),
        ),
      );
    }

    return SizedBox(
      width: 96,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: children),
      ),
    );
  }
}

// НИЖНЯЯ ПАНЕЛЬ ВКЛАДОК (телефон)
// На телефоне вертикальный рельс слева съедал бы ширину экрана, поэтому те
// же вкладки переезжают вниз. Кнопки крупные — по ним удобно попадать
// пальцем, а подписи подсказывают раздел без наведения.
class BottomRail extends StatelessWidget {
  const BottomRail({super.key, required this.selected, required this.onSelect});

  final MenuTab selected;
  final ValueChanged<MenuTab> onSelect;

  // Высоту знает главное меню: по ней оно отсчитывает место под мини-плеер.
  static const double height = 64;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          for (final tab in MenuTab.values)
            Expanded(
              child: _BottomRailButton(
                tab: tab,
                selected: tab == selected,
                onTap: () => onSelect(tab),
              ),
            ),
        ],
      ),
    );
  }
}

class _BottomRailButton extends StatefulWidget {
  const _BottomRailButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final MenuTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_BottomRailButton> createState() => _BottomRailButtonState();
}

class _BottomRailButtonState extends State<_BottomRailButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Подложка-«таблетка»: активная вкладка подсвечена фиолетовым,
            // но сама иконка остаётся 21 пиксель — панель не выглядит тяжёлой.
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: 40,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.purple.withValues(alpha: 0.20)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(13),
              ),
              child: SkinIcon(
                file: selected
                    ? '${widget.tab.name}_active.png'
                    : '${widget.tab.name}.png',
                size: 21,
                color: selected
                    ? AppColors.purpleLight
                    : (_hover ? AppColors.ink : AppColors.inkDim),
                fallback: selected ? widget.tab.activeIcon : widget.tab.icon,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              widget.tab.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? AppColors.purpleLight : AppColors.inkDim,
                fontSize: 9.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailButton extends StatefulWidget {
  const _RailButton({
    required this.tab,
    required this.selected,
    required this.size,
    required this.duration,
    required this.onTap,
  });

  final MenuTab tab;
  final bool selected;
  final double size;
  final Duration duration;
  final VoidCallback onTap;

  @override
  State<_RailButton> createState() => _RailButtonState();
}

class _RailButtonState extends State<_RailButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return Tooltip(
      message: widget.tab.title,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedScale(
            // Активная кнопка крупнее; наведение — лёгкий отклик.
            scale: selected ? 1.16 : (_hover ? 1.05 : 1.0),
            duration: widget.duration,
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: widget.duration,
              curve: Curves.easeOutCubic,
              width: widget.size,
              height: widget.size,
              // Выравнивание обязательно: без него контейнер отдаёт картинке
              // жёсткие 48×48 и size у иконки игнорируется.
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: selected
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [AppColors.purpleDeep, AppColors.purple],
                      )
                    : null,
                color: selected
                    ? null
                    : (_hover ? AppColors.surface : Colors.transparent),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected
                      ? Colors.transparent
                      : AppColors.border.withValues(alpha: _hover ? 0.9 : 0.55),
                ),
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: AppColors.purple.withValues(alpha: 0.35),
                          blurRadius: 20,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: SkinIcon(
                file: selected
                    ? '${widget.tab.name}_active.png'
                    : '${widget.tab.name}.png',
                // Картинка внутри кнопки — 38 из 48, примерно на 20 % мельче
                // прежней: сама кнопка осталась 48×48, воздуха по краям больше.
                size: 38,
                color: selected
                    ? Colors.white
                    : (_hover ? AppColors.ink : AppColors.inkDim),
                fallback: selected ? widget.tab.activeIcon : widget.tab.icon,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
