import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Teclado numérico grande tipo caja registradora para cobrar un monto
/// directo sin escanear ni buscar.
///
/// Permite sumar varios precios (`15 + 22 + 8`) antes de agregar el total
/// a la cuenta como un renglón libre (sin descontar inventario).
class ManualAmountPad extends StatefulWidget {
  const ManualAmountPad({super.key, required this.onAdd, this.initialConcept});

  /// Concepto precargado (ej. texto dictado no encontrado).
  final String? initialConcept;

  /// Recibe el monto total y el concepto (nunca vacío).
  final void Function(double monto, String concepto) onAdd;

  @override
  State<ManualAmountPad> createState() => _ManualAmountPadState();
}

class _ManualAmountPadState extends State<ManualAmountPad> {
  late final TextEditingController _concepto = TextEditingController(
    text: widget.initialConcept ?? 'Venta rápida',
  );

  String _entrada = '';
  double _acumulado = 0;
  final List<String> _partes = <String>[];

  @override
  void dispose() {
    _concepto.dispose();
    super.dispose();
  }

  double get _entradaValor => double.tryParse(_entrada) ?? 0;

  double get _total => _acumulado + _entradaValor;

  String get _expresion {
    final partes = [..._partes];
    if (_entrada.isNotEmpty) {
      partes.add(_entrada);
    }
    return partes.join(' + ');
  }

  void _tecla(String valor) {
    setState(() {
      switch (valor) {
        case '⌫':
          if (_entrada.isNotEmpty) {
            _entrada = _entrada.substring(0, _entrada.length - 1);
          }
        case '.':
          if (_entrada.isEmpty) {
            _entrada = '0.';
          } else if (!_entrada.contains('.')) {
            _entrada = '$_entrada.';
          }
        case '+':
          if (_entradaValor > 0) {
            _acumulado += _entradaValor;
            _partes.add(_entrada);
            _entrada = '';
          }
        default:
          // dígitos
          if (_entrada.length >= 10) {
            return;
          }
          final punto = _entrada.indexOf('.');
          if (punto != -1 && _entrada.length - punto > 2) {
            return; // máximo 2 decimales
          }
          if (_entrada == '0') {
            _entrada = valor;
          } else {
            _entrada = '$_entrada$valor';
          }
      }
    });
    unawaited(HapticFeedback.selectionClick());
  }

  void _agregar() {
    if (_total <= 0) {
      return;
    }
    final monto = double.parse(_total.toStringAsFixed(2));
    final concepto = _concepto.text.trim().isEmpty
        ? 'Venta rápida'
        : _concepto.text.trim();
    widget.onAdd(monto, concepto);
    setState(() {
      _entrada = '';
      _acumulado = 0;
      _partes.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 18,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Visor grande del monto.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppTheme.velvetSurface.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.glassBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _expresion.isEmpty ? '0' : _expresion,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.roseMuted.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    formatMoney(_total),
                    style: const TextStyle(
                      fontSize: 42,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.2,
                      color: AppTheme.sand,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Concepto / nota.
          GlassTextField(
            controller: _concepto,
            hint: 'Concepto / Nota',
            icon: Icons.edit_note_rounded,
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: 10),
          // Teclado numérico propio (no depende del teclado nativo).
          for (final fila in const [
            ['7', '8', '9'],
            ['4', '5', '6'],
            ['1', '2', '3'],
            ['.', '0', '⌫'],
          ]) ...[
            Row(
              children: [
                for (final tecla in fila) ...[
                  Expanded(
                    child: _Tecla(label: tecla, onTap: () => _tecla(tecla)),
                  ),
                  if (tecla != fila.last) const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 8),
          ],
          GlassButton(
            label: '+ Sumar',
            icon: Icons.add_rounded,
            fontSize: 14,
            padding: const EdgeInsets.symmetric(vertical: 11),
            onPressed: _entradaValor > 0 ? () => _tecla('+') : null,
          ),
          const SizedBox(height: 8),
          GlassButton(
            label: 'Agregar a la cuenta',
            icon: Icons.add_shopping_cart_rounded,
            primary: true,
            fontSize: 15.5,
            padding: const EdgeInsets.symmetric(vertical: 15),
            onPressed: _total > 0 ? _agregar : null,
          ),
        ],
      ),
    );
  }
}

class _Tecla extends StatelessWidget {
  const _Tecla({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final esBorrar = label == '⌫';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1C3D42),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: esBorrar
              ? const Icon(
                  Icons.backspace_outlined,
                  size: 22,
                  color: AppTheme.sand,
                )
              : Text(
                  label,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.sandLight,
                  ),
                ),
        ),
      ),
    );
  }
}
