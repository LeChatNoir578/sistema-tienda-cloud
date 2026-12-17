import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../services/api_service.dart';
import '../services/category_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Diálogo rápido para crear una categoría nueva desde cualquier selector.
///
/// Devuelve el nombre de la categoría creada o `null` si se cancela.
class CreateCategoryDialog extends StatefulWidget {
  const CreateCategoryDialog({super.key, required this.api});

  final ApiService api;

  static Future<String?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.60),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: CreateCategoryDialog(api: api),
      ),
    );
  }

  @override
  State<CreateCategoryDialog> createState() => _CreateCategoryDialogState();
}

class _CreateCategoryDialogState extends State<CreateCategoryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();

  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final creada = await CategoryService.instance.crear(
        widget.api,
        _nombre.text.trim(),
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(creada);
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'No se pudo crear la categoría.');
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const GlassIcon(
                        icon: Icons.new_label_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Nueva categoría',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: AppTheme.ivory,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Se agrega al catálogo de toda la tienda',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.mint,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: _guardando
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 16),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 14),
                  ],
                  GlassTextField(
                    controller: _nombre,
                    hint: 'Ej. Lácteos, Limpieza, Papelería...',
                    icon: Icons.label_outline_rounded,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _guardar(),
                    validator: (value) {
                      if ((value ?? '').trim().length < 2) {
                        return 'Escribe al menos 2 caracteres';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Guardar categoría',
                    icon: Icons.save_outlined,
                    primary: true,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 17),
                    loading: _guardando,
                    onPressed: _guardando ? null : _guardar,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
