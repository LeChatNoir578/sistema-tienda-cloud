import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../models/extra.dart';
import '../services/api_service.dart';
import '../services/offline_queue.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Modal "+ Agregar Importe": envases dejados o prestados.
class AgregarImporteDialog extends StatefulWidget {
  const AgregarImporteDialog({super.key, required this.api});

  final ApiService api;

  static Future<Deposito?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<Deposito>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: AgregarImporteDialog(api: api),
      ),
    );
  }

  @override
  State<AgregarImporteDialog> createState() => _AgregarImporteDialogState();
}

class _AgregarImporteDialogState extends State<AgregarImporteDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _dinero = TextEditingController();
  final _envases = TextEditingController(text: '1');

  bool _prestado = false;
  bool _guardando = false;
  String? _error;

  int get _envasesValor => int.tryParse(_envases.text.trim()) ?? 1;

  @override
  void dispose() {
    _nombre.dispose();
    _dinero.dispose();
    _envases.dispose();
    super.dispose();
  }

  void _ajustarEnvases(int delta) {
    final nuevo = _envasesValor + delta;
    if (nuevo < 1) {
      return;
    }
    setState(() => _envases.text = '$nuevo');
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final dinero = _prestado ? 0.0 : (parseDecimal(_dinero.text) ?? 0);

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      final creado = await widget.api.crearDeposito(
        nombre: _nombre.text,
        envases: _envasesValor,
        prestado: _prestado,
        dineroARegresar: dinero,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(creado);
    } on ApiException catch (error) {
      // Sin conexión o servidor dormido: se guarda para subir al reconectar.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('create_deposit', {
          'name': _nombre.text.trim(),
          'bottles_count': _envasesValor,
          'is_borrowed': _prestado,
          'refund_amount': dinero,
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
      setState(() => _error = 'No se pudo guardar el importe.');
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
                        icon: Icons.local_drink_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Text(
                          'Agregar importe',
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
                  const SizedBox(height: 16),
                  Text(
                    'NÚMERO DE ENVASES',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      GlassIconButton(
                        icon: Icons.remove_rounded,
                        size: 54,
                        iconSize: 27,
                        color: AppTheme.sand,
                        tooltip: 'Un envase menos',
                        onPressed: _envasesValor <= 1
                            ? null
                            : () => _ajustarEnvases(-1),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassTextField(
                          controller: _envases,
                          hint: '1',
                          icon: Icons.numbers_rounded,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          textInputAction: TextInputAction.next,
                          onChanged: (_) => setState(() {}),
                          validator: (value) {
                            final parsed = int.tryParse((value ?? '').trim());
                            if (parsed == null || parsed < 1) {
                              return 'Mínimo 1 envase';
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      GlassIconButton(
                        icon: Icons.add_rounded,
                        size: 54,
                        iconSize: 27,
                        color: AppTheme.sand,
                        tooltip: 'Un envase más',
                        onPressed: () => _ajustarEnvases(1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: _guardando
                        ? null
                        : () => setState(() => _prestado = !_prestado),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Checkbox(
                            value: _prestado,
                            onChanged: (v) =>
                                setState(() => _prestado = v ?? false),
                            activeColor: AppTheme.sand,
                            checkColor: AppTheme.velvetBlack,
                            side: const BorderSide(
                              color: AppTheme.mint,
                              width: 1.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Envase prestado (sin dinero a regresar)',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: AppTheme.ivory,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_prestado)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xCC1C1C1E),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.glassBorder),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 18,
                            color: AppTheme.sand,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Envase prestado · se devolverá sin dinero',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.sand,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    GlassTextField(
                      controller: _dinero,
                      hint: 'Dinero a regresar (\$) *',
                      icon: Icons.attach_money_rounded,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                      ],
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _guardar(),
                      validator: (value) {
                        if (_prestado) {
                          return null;
                        }
                        final parsed = parseDecimal(value ?? '');
                        if (parsed == null || parsed < 0) {
                          return 'Monto inválido';
                        }
                        return null;
                      },
                    ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Guardar Importe',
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
