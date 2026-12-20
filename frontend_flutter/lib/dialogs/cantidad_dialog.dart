import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Diálogo numérico ultra-rápido para fijar la cantidad de un producto.
///
/// - Campo gigante con autofocus y el número actual ya seleccionado.
/// - Atajos de un toque: +5, +10, +12, +20, +24 y Limpiar / 1.
/// - Subtotal en vivo: `24 × $2.00 = $48.00`.
///
/// El estado es local al diálogo: escribir o tocar atajos no reconstruye la
/// pantalla que lo abrió.
class CantidadDialog extends StatefulWidget {
  const CantidadDialog({
    super.key,
    required this.nombre,
    required this.precio,
    this.inicial = 1,
    this.max,
    this.mensajeMax,
  });

  final String nombre;
  final double precio;
  final int inicial;

  /// Tope opcional (stock disponible). Si se excede se muestra error.
  final int? max;
  final String? mensajeMax;

  static Future<int?> show(
    BuildContext context, {
    required String nombre,
    required double precio,
    int inicial = 1,
    int? max,
    String? mensajeMax,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: CantidadDialog(
          nombre: nombre,
          precio: precio,
          inicial: inicial,
          max: max,
          mensajeMax: mensajeMax,
        ),
      ),
    );
  }

  @override
  State<CantidadDialog> createState() => _CantidadDialogState();
}

class _CantidadDialogState extends State<CantidadDialog> {
  static const List<int> _atajos = <int>[5, 10, 12, 20, 24];

  late final TextEditingController _cantidad;
  late final FocusNode _foco;

  int get _valor => int.tryParse(_cantidad.text.trim()) ?? 0;

  bool get _excedeMax => widget.max != null && _valor > widget.max!;

  bool get _valido => _valor >= 1 && !_excedeMax;

  double get _subtotal => _valor * widget.precio;

  @override
  void initState() {
    super.initState();
    _cantidad = TextEditingController(text: '${widget.inicial}');
    _foco = FocusNode();
    // Número actual seleccionado: escribir reemplaza directo.
    _cantidad.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _cantidad.text.length,
    );
  }

  @override
  void dispose() {
    _cantidad.dispose();
    _foco.dispose();
    super.dispose();
  }

  /// Fija el valor desde un atajo (o limpia a 1).
  void _fijar(int valor) {
    setState(() {
      _cantidad.text = '$valor';
      _cantidad.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _cantidad.text.length,
      );
    });
    _foco.requestFocus();
  }

  void _aplicar() {
    if (!_valido) {
      return;
    }
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(_valor);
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
                      icon: Icons.numbers_rounded,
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
                            'Cantidad',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              color: AppTheme.ivory,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.nombre,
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
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(color: AppTheme.glassBorder, height: 1),
                const SizedBox(height: 16),
                TextField(
                  controller: _cantidad,
                  focusNode: _foco,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _aplicar(),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppTheme.ivory,
                    fontSize: 52,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    height: 1.1,
                  ),
                  cursorColor: AppTheme.sand,
                  decoration: InputDecoration(
                    hintText: '1',
                    hintStyle: TextStyle(
                      color: AppTheme.mint.withValues(alpha: 0.35),
                      fontSize: 52,
                      fontWeight: FontWeight.w800,
                    ),
                    filled: true,
                    fillColor: AppTheme.velvetSurface.withValues(alpha: 0.80),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: const BorderSide(color: AppTheme.glassBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(
                        color: _excedeMax
                            ? AppTheme.danger.withValues(alpha: 0.85)
                            : const Color(0x99526A6F),
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(
                        color: _excedeMax
                            ? AppTheme.danger
                            : AppTheme.sand.withValues(alpha: 0.9),
                        width: 1.8,
                      ),
                    ),
                    suffixIcon: Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Icon(
                        Icons.edit_rounded,
                        size: 20,
                        color: AppTheme.mint.withValues(alpha: 0.8),
                      ),
                    ),
                  ),
                ),
                if (_excedeMax) ...[
                  const SizedBox(height: 6),
                  Text(
                    widget.mensajeMax ?? 'Solo hay ${widget.max} disponibles.',
                    style: const TextStyle(
                      color: AppTheme.danger,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final atajo in _atajos)
                      _AtajoChip(label: '+$atajo', onTap: () => _fijar(atajo)),
                    _AtajoChip(
                      label: 'Limpiar / 1',
                      icon: Icons.refresh_rounded,
                      onTap: () => _fijar(1),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.slateSecondary.withValues(alpha: 0.40),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x99526A6F)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$_valor × ${formatMoney(widget.precio)}',
                          style: const TextStyle(
                            fontSize: 14,
                            color: AppTheme.mint,
                          ),
                        ),
                      ),
                      Text(
                        '= ${formatMoney(_subtotal)}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                GlassButton(
                  label: 'Aplicar',
                  icon: Icons.check_rounded,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 17),
                  onPressed: _valido ? _aplicar : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AtajoChip extends StatelessWidget {
  const _AtajoChip({required this.label, required this.onTap, this.icon});

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xCC334B51),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x99526A6F)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: AppTheme.sand),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.sand,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
