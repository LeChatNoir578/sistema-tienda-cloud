import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../theme/app_theme.dart';

/// Una opción del [CategoryDropdown].
class CategoryOption {
  const CategoryOption({
    required this.value,
    required this.label,
    this.badge = false,
    this.deletable = false,
  });

  final String value;
  final String label;

  /// Punto discreto en arena `#D8BCA8` (ej. hay pendientes de precio).
  final bool badge;

  /// `true` si es una categoría personalizada y admite eliminarse.
  final bool deletable;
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
    this.onCreate,
    this.onDelete,
  });

  /// Valor actual (`value` de una [CategoryOption]).
  final String value;
  final List<CategoryOption> options;
  final void Function(String value) onChanged;
  final String hint;
  final IconData icon;

  /// Si se define, el menú muestra "+ Crear nueva categoría" al final.
  /// Debe devolver el nombre creado (o `null` si se canceló).
  final Future<String?> Function()? onCreate;

  /// Si se define, cada opción con [CategoryOption.deletable] muestra el
  /// botón de eliminar (`Icons.delete_outline`). El llamador pide confirmación.
  final Future<void> Function(CategoryOption option)? onDelete;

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
                      // Altura acotada + lista perezosa: el menú nunca desborda
                      // aunque haya muchas categorías o el espacio sea corto.
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 260),
                        child: ListView.builder(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount:
                              widget.options.length +
                              (widget.onCreate != null ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (index >= widget.options.length) {
                              return _OptionTile(
                                option: CategoryOption(
                                  value: '__crear__',
                                  label: AppSettings.t('crear_categoria'),
                                ),
                                selected: false,
                                destacado: true,
                                onTap: () async {
                                  setState(() => _open = false);
                                  final creada = await widget.onCreate!();
                                  if (creada != null && creada.isNotEmpty) {
                                    widget.onChanged(creada);
                                  }
                                },
                              );
                            }
                            final option = widget.options[index];
                            return _OptionTile(
                              option: option,
                              selected: option.value == widget.value,
                              onTap: () {
                                widget.onChanged(option.value);
                                setState(() => _open = false);
                              },
                              onDelete: widget.onDelete != null &&
                                      option.deletable
                                  ? () {
                                      setState(() => _open = false);
                                      widget.onDelete!(option);
                                    }
                                  : null,
                            );
                          },
                        ),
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
    this.onDelete,
    this.destacado = false,
  });

  final CategoryOption option;
  final bool selected;
  final VoidCallback onTap;

  /// Acción para eliminar una categoría personalizada (opcional).
  final VoidCallback? onDelete;

  /// Opción especial de acción (ej. crear categoría) en arena lunar.
  final bool destacado;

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
                    color: destacado
                        ? AppTheme.sand
                        : (selected ? AppTheme.sand : AppTheme.sandLight),
                    fontSize: 14,
                    fontWeight: destacado || selected
                        ? FontWeight.w800
                        : FontWeight.w600,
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
              if (destacado)
                const Icon(
                  Icons.add_circle_outline_rounded,
                  size: 18,
                  color: AppTheme.sand,
                )
              else if (selected)
                Icon(Icons.check_rounded, size: 18, color: AppTheme.sand),
              if (onDelete != null) ...[
                const SizedBox(width: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onDelete,
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      size: 19,
                      color: AppTheme.danger,
                    ),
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
