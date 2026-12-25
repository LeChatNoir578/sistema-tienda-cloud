import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../services/api_service.dart';
import '../services/category_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Confirmación para eliminar una categoría personalizada.
///
/// Avisa cuántos productos están dentro y deja claro que se conservarán
/// moviéndose a `Sin categoría`. Devuelve el mensaje del backend si se
/// eliminó, o `null` si el usuario canceló.
class DeleteCategoryDialog extends StatefulWidget {
  const DeleteCategoryDialog({
    super.key,
    required this.api,
    required this.categoria,
  });

  final ApiService api;
  final CategoriaItem categoria;

  static Future<String?> show(
    BuildContext context, {
    required ApiService api,
    required CategoriaItem categoria,
  }) async {
    final theme = GlassThemeScope.maybeOf(context) ?? ScreenTheme.dashboardFallback;
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.64),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: DeleteCategoryDialog(api: api, categoria: categoria),
      ),
    );
  }

  @override
  State<DeleteCategoryDialog> createState() => _DeleteCategoryDialogState();
}

class _DeleteCategoryDialogState extends State<DeleteCategoryDialog> {
  int? _conteo;
  bool _cargandoConteo = true;
  bool _eliminando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargarConteo();
  }

  Future<void> _cargarConteo() async {
    try {
      final total = await widget.api.contarProductosCategoria(
        widget.categoria.id,
      );
      if (!mounted) return;
      setState(() {
        _conteo = total;
        _cargandoConteo = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _cargandoConteo = false);
    }
  }

  Future<void> _eliminar() async {
    if (_eliminando) return;
    setState(() {
      _eliminando = true;
      _error = null;
    });
    try {
      final resultado = await CategoryService.instance.eliminar(
        widget.api,
        widget.categoria.id,
      );
      if (!mounted) return;
      Navigator.of(context).pop(resultado.mensaje);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo eliminar la categoría. Intenta de nuevo.');
    } finally {
      if (mounted) setState(() => _eliminando = false);
    }
  }

  String get _resumen {
    if (_cargandoConteo) {
      return 'Revisando cuántos productos están dentro...';
    }
    if (_conteo == null) {
      return 'Los productos que estén dentro de esta categoría se conservarán '
          'y pasarán a "Sin categoría".';
    }
    if (_conteo == 0) {
      return 'No hay productos dentro de esta categoría. '
          'Se eliminará del catálogo.';
    }
    final etiqueta = _conteo == 1 ? 'producto' : 'productos';
    return 'Hay $_conteo $etiqueta dentro de esta categoría. '
        'No se borrarán: se moverán a "Sin categoría".';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: GlassContainer(
          padding: const EdgeInsets.all(22),
          borderRadius: 22,
          blur: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const GlassIcon(
                    icon: Icons.delete_outline_rounded,
                    size: 46,
                    iconSize: 23,
                    color: AppTheme.danger,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '¿Eliminar la categoría "${widget.categoria.nombre}"?',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          height: 1.25,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.velvetSurface.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.glassBorder),
                ),
                child: Row(
                  children: [
                    if (_cargandoConteo)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        (_conteo ?? 0) > 0
                            ? Icons.inventory_2_outlined
                            : Icons.label_off_outlined,
                        size: 18,
                        color: AppTheme.sand,
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _resumen,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.35,
                          color: AppTheme.sandLight,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                GlassErrorBox(message: _error!),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: GlassButton(
                      label: 'Cancelar',
                      icon: Icons.close_rounded,
                      expanded: true,
                      fontSize: 13.5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 12,
                      ),
                      onPressed: _eliminando
                          ? null
                          : () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassButton(
                      label: 'Eliminar',
                      icon: Icons.delete_outline_rounded,
                      filled: true,
                      tint: AppTheme.danger,
                      foreground: Colors.white,
                      expanded: true,
                      fontSize: 13.5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 12,
                      ),
                      loading: _eliminando,
                      onPressed: _eliminando ? null : _eliminar,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// Pide confirmación y elimina una categoría por nombre (si es personalizada).
///
/// Devuelve `true` si se eliminó. Pensado para los selectores de categoría.
Future<bool> confirmarYEliminarCategoria(
  BuildContext context, {
  required ApiService api,
  required String nombre,
}) async {
  final item = CategoryService.instance.buscar(nombre);
  if (item == null || !item.esPersonalizada) {
    return false;
  }
  final mensaje = await DeleteCategoryDialog.show(
    context,
    api: api,
    categoria: item,
  );
  if (!context.mounted || mensaje == null) {
    return false;
  }
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(mensaje)));
  return true;
}
