import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../models/producto.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Modal rápido para restar un monto al total de la cuenta.
///
/// Devuelve la [Deduccion] aplicada o `null` si se cancela.
class DeductionDialog extends StatefulWidget {
  const DeductionDialog({super.key, this.subtotal = 0});

  final double subtotal;

  static Future<Deduccion?> show(
    BuildContext context, {
    ScreenTheme? theme,
    double subtotal = 0,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<Deduccion>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: DeductionDialog(subtotal: subtotal),
      ),
    );
  }

  @override
  State<DeductionDialog> createState() => _DeductionDialogState();
}

class _DeductionDialogState extends State<DeductionDialog> {
  static const List<double> _montosRapidos = <double>[5, 10, 20, 50];
  static const List<String> _motivos = <String>[
    'Envase',
    'Descuento',
    'Producto devuelto',
    'Otro',
  ];

  final _formKey = GlobalKey<FormState>();
  final _monto = TextEditingController();
  String _motivo = _motivos.first;

  @override
  void dispose() {
    _monto.dispose();
    super.dispose();
  }

  void _fijarMonto(double valor) {
    setState(() {
      _monto.text = valor.toStringAsFixed(2);
    });
  }

  void _aplicar() {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final monto = parseDecimal(_monto.text) ?? 0;
    if (monto <= 0) {
      return;
    }
    Navigator.of(context).pop(
      Deduccion(motivo: _motivo, monto: double.parse(monto.toStringAsFixed(2))),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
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
                        icon: Icons.remove_circle_outline_rounded,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.terracotta,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Restar a la cuenta',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: AppTheme.ivory,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'El total final nunca queda en negativo',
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
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 16),
                  Text(
                    'MONTO A RESTAR (\$)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _monto,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.done,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    onFieldSubmitted: (_) => _aplicar(),
                    style: const TextStyle(
                      color: AppTheme.ivory,
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                    ),
                    cursorColor: AppTheme.emeraldGlow,
                    decoration: InputDecoration(
                      hintText: '0.00',
                      hintStyle: TextStyle(
                        color: AppTheme.mint.withValues(alpha: 0.35),
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                      ),
                      prefixText: '\$ ',
                      prefixStyle: const TextStyle(
                        color: AppTheme.terracottaLight,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                      ),
                      filled: true,
                      fillColor: AppTheme.velvetSurface.withValues(alpha: 0.80),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 18,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: AppTheme.glassBorder,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: AppTheme.glassBorder,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: AppTheme.emeraldGlow.withValues(alpha: 0.9),
                          width: 1.8,
                        ),
                      ),
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: AppTheme.terracotta.withValues(alpha: 0.9),
                        ),
                      ),
                    ),
                    validator: (value) {
                      final parsed = parseDecimal(value ?? '');
                      if (parsed == null || parsed <= 0) {
                        return 'Escribe un monto mayor a 0';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      for (final monto in _montosRapidos) ...[
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: GlassButton(
                              label: '-\$${monto.toStringAsFixed(0)}',
                              filled: true,
                              tint: AppTheme.terracotta,
                              fontSize: 15,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              onPressed: () => _fijarMonto(monto),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'MOTIVO',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final motivo in _motivos)
                        _MotivoChip(
                          label: motivo,
                          selected: _motivo == motivo,
                          onTap: () => setState(() => _motivo = motivo),
                        ),
                    ],
                  ),
                  if (widget.subtotal > 0) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: AppTheme.mint,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'Subtotal actual: ${formatMoney(widget.subtotal)}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.mint,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 20),
                  GlassButton(
                    label: 'Aplicar resta',
                    icon: Icons.check_rounded,
                    primary: true,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 17),
                    onPressed: _aplicar,
                  ),
                  const SizedBox(height: 8),
                  GlassButton(
                    label: 'Cancelar',
                    icon: Icons.close_rounded,
                    onPressed: () => Navigator.of(context).pop(),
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

class _MotivoChip extends StatelessWidget {
  const _MotivoChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.emeraldGlow : AppTheme.mint;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.emerald.withValues(alpha: 0.55)
                : AppTheme.velvetSurface.withValues(alpha: 0.70),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: color.withValues(alpha: selected ? 0.9 : 0.28),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.cautiousBlue : AppTheme.ivory,
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
