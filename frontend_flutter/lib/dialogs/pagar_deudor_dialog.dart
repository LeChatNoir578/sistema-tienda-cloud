import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../models/deudor.dart';
import '../services/api_service.dart';
import '../services/offline_queue.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Diálogo de abono o liquidación de una cuenta de fiado.
class PagarDeudorDialog extends StatefulWidget {
  const PagarDeudorDialog({super.key, required this.api, required this.deudor});

  final ApiService api;
  final Deudor deudor;

  static Future<PagoResultado?> show(
    BuildContext context, {
    required ApiService api,
    required Deudor deudor,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<PagoResultado>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: PagarDeudorDialog(api: api, deudor: deudor),
      ),
    );
  }

  @override
  State<PagarDeudorDialog> createState() => _PagarDeudorDialogState();
}

class _PagarDeudorDialogState extends State<PagarDeudorDialog> {
  final _abono = TextEditingController();

  bool _cobrando = false;
  bool _registrarEnCorte = false;
  String? _error;

  double get _deuda => widget.deudor.totalDeuda;

  double get _abonoValor => parseDecimal(_abono.text) ?? 0;

  double get _nuevoSaldo {
    final saldo = _deuda - _abonoValor;
    return saldo < 0 ? 0 : saldo;
  }

  @override
  void dispose() {
    _abono.dispose();
    super.dispose();
  }

  Future<void> _pagar(double monto) async {
    if (monto <= 0 || _cobrando) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _cobrando = true;
      _error = null;
    });
    try {
      final resultado = await widget.api.pagarDeuda(
        widget.deudor.id,
        monto: monto,
        registrarEnCorte: _registrarEnCorte,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(resultado);
    } on ApiException catch (error) {
      // Sin conexión o servidor dormido: se guarda para subir al reconectar.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('pay_debtor', {
          'debtor_id': widget.deudor.id,
          'amount': monto,
          if (_registrarEnCorte) 'registrar_en_corte': true,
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
      setState(() => _error = 'No se pudo registrar el abono.');
    } finally {
      if (mounted) {
        setState(() => _cobrando = false);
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
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const GlassIcon(
                      icon: Icons.payments_outlined,
                      size: 52,
                      iconSize: 26,
                      color: AppTheme.sand,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Pagar / Abonar',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              color: AppTheme.ivory,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.deudor.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.mint,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cerrar',
                      onPressed: _cobrando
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
                Text(
                  'DEBE',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.mint.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  formatMoney(_deuda),
                  style: const TextStyle(
                    fontSize: 40,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    color: AppTheme.sand,
                  ),
                ),
                const SizedBox(height: 16),
                GlassButton(
                  label: 'Liquidar todo (${formatMoney(_deuda)})',
                  icon: Icons.done_all_rounded,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 17),
                  loading: _cobrando,
                  onPressed: _cobrando ? null : () => _pagar(_deuda),
                ),
                const SizedBox(height: 16),
                Text(
                  'ABONO PARCIAL (\$)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.mint.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _abono,
                  hint: 'Ej. 50.00',
                  icon: Icons.attach_money_rounded,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _pagar(_abonoValor),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC334B51),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x99526A6F)),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Nuevo saldo',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.mint,
                          ),
                        ),
                      ),
                      Text(
                        formatMoney(_nuevoSaldo),
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: _nuevoSaldo > 0
                              ? AppTheme.ivory
                              : AppTheme.sand,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: _cobrando
                      ? null
                      : () => setState(
                          () => _registrarEnCorte = !_registrarEnCorte,
                        ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: Checkbox(
                          value: _registrarEnCorte,
                          onChanged: (v) =>
                              setState(() => _registrarEnCorte = v ?? false),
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
                          'Registrar el abono en el corte del día',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                GlassButton(
                  label: 'Abonar',
                  icon: Icons.savings_outlined,
                  fontSize: 15.5,
                  loading: _cobrando,
                  onPressed: _cobrando || _abonoValor <= 0
                      ? null
                      : () => _pagar(_abonoValor),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
