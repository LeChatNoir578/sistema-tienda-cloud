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

/// Modal para crear una cuenta de fiado o anotar más a una existente.
class AgregarDeudorDialog extends StatefulWidget {
  const AgregarDeudorDialog({
    super.key,
    required this.api,
    this.deudor,
    this.carrito = const <DeudorItem>[],
  });

  final ApiService api;

  /// Si viene, se suma a su cuenta en lugar de crear otra.
  final Deudor? deudor;

  /// Productos del carrito actual que se pueden jalar.
  final List<DeudorItem> carrito;

  static Future<Deudor?> show(
    BuildContext context, {
    required ApiService api,
    Deudor? deudor,
    List<DeudorItem> carrito = const <DeudorItem>[],
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<Deudor>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: AgregarDeudorDialog(api: api, deudor: deudor, carrito: carrito),
      ),
    );
  }

  @override
  State<AgregarDeudorDialog> createState() => _AgregarDeudorDialogState();
}

class _AgregarDeudorDialogState extends State<AgregarDeudorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _motivo = TextEditingController();
  final _telefono = TextEditingController();
  final _itemNombre = TextEditingController();
  final _itemPrecio = TextEditingController();
  final _total = TextEditingController();

  final List<DeudorItem> _items = <DeudorItem>[];

  bool _guardando = false;
  bool _totalManual = false;
  String? _error;

  bool get _esCargo => widget.deudor != null;

  @override
  void initState() {
    super.initState();
    final deudor = widget.deudor;
    if (deudor != null) {
      _nombre.text = deudor.nombre;
      _motivo.text = deudor.motivo ?? '';
    }
  }

  @override
  void dispose() {
    _nombre.dispose();
    _motivo.dispose();
    _telefono.dispose();
    _itemNombre.dispose();
    _itemPrecio.dispose();
    _total.dispose();
    super.dispose();
  }

  double get _sumaItems =>
      _items.fold<double>(0, (total, item) => total + item.subtotal);

  void _recalcularTotal() {
    if (_totalManual) {
      return;
    }
    final suma = _sumaItems;
    _total.text = suma > 0 ? suma.toStringAsFixed(2) : '';
  }

  void _agregarItem() {
    final nombre = _itemNombre.text.trim();
    if (nombre.isEmpty) {
      return;
    }
    final precio = parseDecimal(_itemPrecio.text) ?? 0;
    setState(() {
      _items.add(DeudorItem(nombre: nombre, precio: precio));
      _itemNombre.clear();
      _itemPrecio.clear();
    });
    _recalcularTotal();
  }

  void _quitarItem(DeudorItem item) {
    setState(() => _items.remove(item));
    _recalcularTotal();
  }

  void _usarCarrito() {
    setState(() {
      _items.addAll(widget.carrito);
    });
    _recalcularTotal();
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final total = parseDecimal(_total.text);
    if (total == null || total <= 0) {
      setState(() => _error = 'Indica cuánto debe (mayor a 0).');
      return;
    }

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      final Deudor resultado;
      if (_esCargo) {
        resultado = await widget.api.cargarDeuda(
          widget.deudor!.id,
          items: _items,
          monto: total,
          motivo: _motivo.text,
        );
      } else {
        resultado = await widget.api.crearDeudor(
          nombre: _nombre.text,
          motivo: _motivo.text,
          telefono: _telefono.text,
          items: _items,
          total: total,
        );
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(resultado);
    } on ApiException catch (error) {
      // Sin conexión o servidor dormido: se guarda para subir al reconectar.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('create_debtor', {
          'name': _nombre.text.trim(),
          if (_motivo.text.trim().isNotEmpty) 'reason': _motivo.text.trim(),
          'items': _items.map((item) => item.toJson()).toList(),
          'total_debt': total,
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
      setState(() => _error = 'No se pudo guardar la cuenta.');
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
          maxWidth: 560,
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
                        icon: Icons.account_balance_wallet_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _esCargo
                                  ? 'Anotar más a ${widget.deudor!.nombre}'
                                  : 'Agregar deudor',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: AppTheme.ivory,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _esCargo
                                  ? 'Debe ${formatMoney(widget.deudor!.totalDeuda)}'
                                  : 'Lo que se llevó y cuánto debe',
                              style: const TextStyle(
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
                  if (!_esCargo)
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
                    )
                  else
                    GlassContainer(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      borderRadius: 12,
                      showShadow: false,
                      blur: 0,
                      child: Row(
                        children: [
                          const Icon(
                            Icons.person_outline_rounded,
                            size: 18,
                            color: AppTheme.sand,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.deudor!.nombre,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.ivory,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _motivo,
                    hint: 'Motivo o nota (opcional): "Paga el viernes"',
                    icon: Icons.sticky_note_2_outlined,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _telefono,
                    hint: 'Teléfono para WhatsApp (opcional)',
                    icon: Icons.phone_outlined,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'QUÉ SE LLEVÓ',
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
                      Expanded(
                        flex: 3,
                        child: GlassTextField(
                          controller: _itemNombre,
                          hint: 'Ej. 2 Sabritas',
                          icon: Icons.shopping_basket_outlined,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: GlassTextField(
                          controller: _itemPrecio,
                          hint: 'Precio (\$)',
                          icon: Icons.attach_money_rounded,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,]'),
                            ),
                          ],
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _agregarItem(),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GlassIconButton(
                        icon: Icons.add_rounded,
                        size: 44,
                        iconSize: 22,
                        color: AppTheme.sand,
                        tooltip: 'Agregar a la lista',
                        onPressed: _agregarItem,
                      ),
                    ],
                  ),
                  if (widget.carrito.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    GlassButton(
                      label: 'Usar carrito actual (${widget.carrito.length})',
                      icon: Icons.shopping_cart_outlined,
                      fontSize: 13.5,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      onPressed: _usarCarrito,
                    ),
                  ],
                  if (_items.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final item in _items)
                          _ItemChip(
                            item: item,
                            onDelete: () => _quitarItem(item),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'CANTIDAD TOTAL QUE DEBE (\$)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: _total,
                    hint: '0.00',
                    icon: Icons.attach_money_rounded,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    onChanged: (_) => setState(() => _totalManual = true),
                  ),
                  if (_sumaItems > 0) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Suma de productos: ${formatMoney(_sumaItems)} '
                      '${_totalManual ? '(puedes editarla)' : '(automática)'}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.roseMuted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  GlassButton(
                    label: _esCargo ? 'Anotar a la cuenta' : 'Guardar Cuenta',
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

class _ItemChip extends StatelessWidget {
  const _ItemChip({required this.item, required this.onDelete});

  final DeudorItem item;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xCC334B51),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x99526A6F)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${item.cantidad}× ${item.nombre}'
            '${item.precio > 0 ? ' · ${formatMoney(item.subtotal)}' : ''}',
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.ivory,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: onDelete,
            child: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AppTheme.roseMuted,
            ),
          ),
        ],
      ),
    );
  }
}
