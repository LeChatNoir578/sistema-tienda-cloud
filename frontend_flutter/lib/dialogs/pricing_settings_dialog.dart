import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/responsive_layout.dart';

/// Margen por defecto y redondeo comercial de la tienda.
class PricingSettingsDialog extends StatefulWidget {
  const PricingSettingsDialog({super.key, this.api});

  final ApiService? api;

  /// Devuelve `true` si se guardó.
  static Future<bool?> show(BuildContext context, {ApiService? api}) {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => PricingSettingsDialog(api: api),
    );
  }

  @override
  State<PricingSettingsDialog> createState() => _PricingSettingsDialogState();
}

class _PricingSettingsDialogState extends State<PricingSettingsDialog> {
  final _multiplicador = TextEditingController(text: '1.22');
  bool _redondear = false;
  bool _cargando = false;
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _multiplicador.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    final api = widget.api;
    if (api == null) return;
    setState(() => _cargando = true);
    try {
      final data = await api.getStoreSettings();
      if (!mounted) return;
      setState(() {
        _multiplicador.text =
            ((data['default_price_multiplier'] as num?)?.toDouble() ?? 1.22)
                .toStringAsFixed(2);
        _redondear = data['round_sale_price'] as bool? ?? false;
        _cargando = false;
      });
    } catch (_) {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _guardar() async {
    final valor = double.tryParse(
      _multiplicador.text.trim().replaceAll(',', '.'),
    );
    if (valor == null || valor <= 0 || valor > 100) {
      setState(() => _error = 'Escribe un margen mayor a 0 (ej. 1.22).');
      return;
    }
    final api = widget.api;
    if (api == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      await api.actualizarSettings({
        'default_price_multiplier': valor,
        'round_sale_price': _redondear,
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _guardando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo guardar el margen.';
        _guardando = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentActual;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ResponsiveCenter(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: Responsive.anchoFormulario(
              MediaQuery.sizeOf(context).width,
              maxWidthMovil: 460,
            ),
          ),
          child: SingleChildScrollView(
            child: GlassContainer(
              padding: const EdgeInsets.all(18),
              borderRadius: 22,
              blur: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.percent_rounded, color: acento, size: 22),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Margen de precios',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 8),
                  ],
                  GlassTextField(
                    controller: _multiplicador,
                    hint: 'Multiplicador (ej. 1.22)',
                    icon: Icons.calculate_outlined,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Redondear el precio de venta hacia arriba a .50',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ),
                      Switch(
                        value: _redondear,
                        activeThumbColor: acento,
                        onChanged: (v) => setState(() => _redondear = v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Ejemplo: costo 10.00 × ${_multiplicador.text} = '
                    '${_ejemplo()}',
                    style: const TextStyle(fontSize: 11, color: AppTheme.mint),
                  ),
                  const SizedBox(height: 12),
                  GlassButton(
                    label: 'Guardar margen',
                    icon: Icons.save_outlined,
                    filled: true,
                    tint: acento,
                    foreground: AppTheme.onAccentActual,
                    fontSize: 14,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    loading: _guardando || _cargando,
                    onPressed: _guardando || _cargando ? null : _guardar,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _ejemplo() {
    final mult =
        double.tryParse(_multiplicador.text.trim().replaceAll(',', '.')) ??
        1.22;
    var precio = 10 * mult;
    if (_redondear) precio = (precio * 2).ceil() / 2;
    return precio.toStringAsFixed(2);
  }
}
