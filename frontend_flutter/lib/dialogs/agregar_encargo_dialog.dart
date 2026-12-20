import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../models/extra.dart';
import '../services/api_service.dart';
import '../services/offline_queue.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Modal "+ Agregar Encargo": pedido especial de una persona.
class AgregarEncargoDialog extends StatefulWidget {
  const AgregarEncargoDialog({super.key, required this.api});

  final ApiService api;

  static Future<Encargo?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<Encargo>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: AgregarEncargoDialog(api: api),
      ),
    );
  }

  @override
  State<AgregarEncargoDialog> createState() => _AgregarEncargoDialogState();
}

class _AgregarEncargoDialogState extends State<AgregarEncargoDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _descripcion = TextEditingController();

  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _nombre.dispose();
    _descripcion.dispose();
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
      final creado = await widget.api.crearEncargo(
        nombre: _nombre.text,
        descripcion: _descripcion.text,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(creado);
    } on ApiException catch (error) {
      // Sin conexión o servidor dormido: se guarda para subir al reconectar.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('create_order', {
          'name': _nombre.text.trim(),
          'description': _descripcion.text.trim(),
        });
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sin conexión: guardado. Se enviará al reconectar.'),
          ),
        );
        Navigator.of(context).pop();
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'No se pudo guardar el encargo.');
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
          maxWidth: 500,
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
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
                        icon: Icons.receipt_long_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Text(
                          'Agregar encargo',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: AppTheme.ivory,
                          ),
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
                    hint: 'Nombre de la persona *',
                    icon: Icons.person_outline_rounded,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Escribe el nombre';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _descripcion,
                    hint:
                        '¿Qué pide? ej. 2 cajas de galletas Marías y '
                        '1 litro de leche deslactosada *',
                    icon: Icons.notes_rounded,
                    maxLines: 5,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Describe el encargo';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Guardar Encargo',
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
