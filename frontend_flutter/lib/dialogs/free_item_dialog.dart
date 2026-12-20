import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Resultado del modal de producto libre / a granel.
class FreeItemResult {
  const FreeItemResult({
    required this.nombre,
    required this.monto,
    this.pesoKg,
    this.guardarEnCatalogo = false,
  });

  final String nombre;

  /// Total a cobrar en este renglón.
  final double monto;

  /// Peso en kg cuando se cobró por peso.
  final double? pesoKg;

  /// Guardar también en catálogo sin código para acceso rápido.
  final bool guardarEnCatalogo;
}

enum _ModoGranel { monto, peso }

/// Diálogo rápido crystal glass para agregar un producto sin código de
/// barras o pesado en báscula (pan, fruta, jamón, queso, tortilla…).
class FreeItemDialog extends StatefulWidget {
  const FreeItemDialog({super.key, required this.api});

  final ApiService api;

  static Future<FreeItemResult?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<FreeItemResult>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: FreeItemDialog(api: api),
      ),
    );
  }

  @override
  State<FreeItemDialog> createState() => _FreeItemDialogState();
}

class _FreeItemDialogState extends State<FreeItemDialog> {
  static const List<String> _conceptos = <String>[
    'Fruta / Verdura',
    'Pan / Tortillas',
    'Cremería / Embutidos',
    'Abarrotes sueltos',
    'Otro',
  ];

  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _monto = TextEditingController();
  final _precioKg = TextEditingController();
  final _peso = TextEditingController();
  final _montoFocus = FocusNode();

  _ModoGranel _modo = _ModoGranel.monto;
  bool _guardarEnCatalogo = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _montoFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _nombre.dispose();
    _monto.dispose();
    _precioKg.dispose();
    _peso.dispose();
    _montoFocus.dispose();
    super.dispose();
  }

  double get _precioKgValor => parseDecimal(_precioKg.text) ?? 0;
  double get _pesoValor => parseDecimal(_peso.text) ?? 0;
  double get _montoDirecto => parseDecimal(_monto.text) ?? 0;

  double get _subtotalCalculado => _modo == _ModoGranel.monto
      ? _montoDirecto
      : (_precioKgValor * _pesoValor);

  bool get _valido {
    final nombre = _nombre.text.trim().isNotEmpty;
    if (!nombre) {
      return false;
    }
    if (_modo == _ModoGranel.monto) {
      return _montoDirecto > 0;
    }
    return _precioKgValor > 0 && _pesoValor > 0;
  }

  void _fijarNombre(String valor) => setState(() => _nombre.text = valor);

  Future<void> _agregar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false) || !_valido) {
      return;
    }
    final monto = double.parse(_subtotalCalculado.toStringAsFixed(2));
    final resultado = FreeItemResult(
      nombre: _nombre.text.trim(),
      monto: monto,
      pesoKg: _modo == _ModoGranel.peso ? _pesoValor : null,
      guardarEnCatalogo: _guardarEnCatalogo,
    );

    if (_guardarEnCatalogo) {
      // Acceso rápido futuro: se guarda en catálogo sin código de barras.
      try {
        await widget.api.crearProducto(
          ProductoInput(
            nombre: resultado.nombre,
            cantidad: 0,
            precioVenta: _modo == _ModoGranel.peso
                ? _precioKgValor
                : resultado.monto,
            categoria: 'Producto libre',
            codigoBarras: null,
            isFreeItem: true,
          ),
        );
      } on ApiException {
        // No bloquear la venta si el catálogo no se pudo guardar.
      } catch (_) {}
    }

    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(resultado);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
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
                        icon: Icons.shopping_bag_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.emeraldGlow,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Producto libre / a granel',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: AppTheme.ivory,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Sin código de barras · no descuenta inventario',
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
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final concepto in _conceptos)
                        _QuickChip(
                          label: concepto,
                          onTap: () =>
                              _fijarNombre(concepto == 'Otro' ? '' : concepto),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  GlassTextField(
                    controller: _nombre,
                    hint: 'Nombre o concepto *',
                    icon: Icons.sell_outlined,
                    textInputAction: TextInputAction.next,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Escribe un nombre';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  // Modo de cobro.
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppTheme.velvetSurface.withValues(alpha: 0.70),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.glassBorder),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _ModoTab(
                            label: 'Monto directo (\$)',
                            icon: Icons.attach_money_rounded,
                            selected: _modo == _ModoGranel.monto,
                            onTap: () =>
                                setState(() => _modo = _ModoGranel.monto),
                          ),
                        ),
                        Expanded(
                          child: _ModoTab(
                            label: 'Por peso (kg)',
                            icon: Icons.scale_outlined,
                            selected: _modo == _ModoGranel.peso,
                            onTap: () =>
                                setState(() => _modo = _ModoGranel.peso),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_modo == _ModoGranel.monto) ...[
                    Text(
                      'MONTO QUE MARCÓ LA BÁSCULA (\$)',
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
                      focusNode: _montoFocus,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textInputAction: TextInputAction.done,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                      ],
                      onChanged: (_) => setState(() {}),
                      onFieldSubmitted: (_) => _agregar(),
                      style: const TextStyle(
                        color: AppTheme.ivory,
                        fontSize: 32,
                        fontWeight: FontWeight.w800,
                      ),
                      cursorColor: AppTheme.emeraldGlow,
                      decoration: InputDecoration(
                        hintText: '0.00',
                        hintStyle: TextStyle(
                          color: AppTheme.mint.withValues(alpha: 0.35),
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                        ),
                        prefixText: '\$ ',
                        prefixStyle: const TextStyle(
                          color: AppTheme.emeraldGlow,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                        filled: true,
                        fillColor: AppTheme.velvetSurface.withValues(
                          alpha: 0.80,
                        ),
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
                      ),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          child: GlassTextField(
                            controller: _precioKg,
                            hint: 'Precio por kg (\$)',
                            icon: Icons.attach_money_rounded,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textInputAction: TextInputAction.next,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.,]'),
                              ),
                            ],
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GlassTextField(
                            controller: _peso,
                            hint: 'Peso (kg, ej. 0.450)',
                            icon: Icons.scale_outlined,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textInputAction: TextInputAction.done,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.,]'),
                              ),
                            ],
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) => _agregar(),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.emerald.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.emeraldGlow.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _modo == _ModoGranel.peso
                                ? '${formatMoney(_precioKgValor)}/kg × ${_pesoValor.toStringAsFixed(3)} kg'
                                : 'Subtotal',
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: AppTheme.mint,
                            ),
                          ),
                        ),
                        Text(
                          formatMoney(_subtotalCalculado),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(
                      () => _guardarEnCatalogo = !_guardarEnCatalogo,
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Checkbox(
                            value: _guardarEnCatalogo,
                            onChanged: (v) =>
                                setState(() => _guardarEnCatalogo = v ?? false),
                            activeColor: AppTheme.emerald,
                            side: const BorderSide(
                              color: AppTheme.mint,
                              width: 1.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Guardar en catálogo sin código (acceso rápido en cobro)',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: AppTheme.ivory,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Agregar al carrito',
                    icon: Icons.add_shopping_cart_rounded,
                    primary: true,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 17),
                    onPressed: _valido ? _agregar : null,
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

class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.velvetSurface.withValues(alpha: 0.70),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 13, color: AppTheme.ivory),
          ),
        ),
      ),
    );
  }
}

class _ModoTab extends StatelessWidget {
  const _ModoTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.emerald.withValues(alpha: 0.55)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? AppColors.cautiousBlue : AppTheme.mint,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? AppColors.cautiousBlue : AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
