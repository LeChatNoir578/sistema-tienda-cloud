import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Una opción del [CategoryDropdown].
class CategoryOption {
  const CategoryOption({
    required this.value,
    required this.label,
    this.badge = false,
  });

  final String value;
  final String label;

  /// Punto discreto en arena `#D8BCA8` (ej. hay pendientes de precio).
  final bool badge;
}

/// Selector desplegable limpio estilo *crystal glass* (`v` / `^`).
///
/// Reemplaza nubes de chips amontonados. Un cuadro compacto muestra la opción
/// activa; al tocarlo despliega un menú ordenado.
class CategoryDropdown extends StatefulWidget {
  const CategoryDropdown({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.hint = 'Todas las categorías',
    this.icon = Icons.tune_rounded,
  });

  /// Valor actual (`value` de una [CategoryOption]).
  final String value;
  final List<CategoryOption> options;
  final void Function(String value) onChanged;
  final String hint;
  final IconData icon;

  @override
  State<CategoryDropdown> createState() => _CategoryDropdownState();
}

class _CategoryDropdownState extends State<CategoryDropdown> {
  bool _open = false;

  CategoryOption? get _selected {
    for (final option in widget.options) {
      if (option.value == widget.value) {
        return option;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.glassSurface.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _open
              ? AppTheme.sand.withValues(alpha: 0.55)
              : AppTheme.glassBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                child: Row(
                  children: [
                    Icon(widget.icon, size: 18, color: AppTheme.sand),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        selected?.label ?? widget.hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected == null
                              ? AppTheme.roseMuted
                              : AppTheme.sandLight,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (widget.options.any((o) => o.badge)) ...[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: AppTheme.sand, // punto suave en arena
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded, // v / ^
                        size: 24,
                        color: AppTheme.sand,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: _open
                ? Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.velvetSurface.withValues(alpha: 0.98),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.glassBorder),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final option in widget.options)
                            _OptionTile(
                              option: option,
                              selected: option.value == widget.value,
                              onTap: () {
                                widget.onChanged(option.value);
                                setState(() => _open = false);
                              },
                            ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final CategoryOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          color: selected
              ? AppTheme.slateSecondary.withValues(alpha: 0.60)
              : Colors.transparent,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? AppTheme.sand : AppTheme.sandLight,
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
              ),
              if (option.badge) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: AppTheme.sand,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (selected)
                Icon(Icons.check_rounded, size: 18, color: AppTheme.sand),
            ],
          ),
        ),
      ),
    );
  }
}
