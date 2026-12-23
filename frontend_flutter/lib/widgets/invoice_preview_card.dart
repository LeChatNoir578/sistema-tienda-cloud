import 'package:flutter/material.dart';

import '../models/nota_proveedor.dart';
import '../theme/app_theme.dart';
import 'glass_button.dart';
import 'glass_container.dart';
import 'landscape_background.dart';

/// Tabla editable de renglones leídos de una nota de proveedor.
///
/// Recalcula los precios de venta en vivo cuando cambia el multiplicador.
class InvoicePreviewCard extends StatefulWidget {
  const InvoicePreviewCard({
    super.key,
    required this.items,
    required this.multiplier,
    required this.roundSalePrice,
    required this.onGuardar,
    this.guardando = false,
    this.error,
  });

  final List<NotaProveedorItem> items;
  final double multiplier;
  final bool roundSalePrice;
  final ValueChanged<List<NotaProveedorItem>> onGuardar;
  final bool guardando;
  final String? error;

  @override
  State<InvoicePreviewCard> createState() => _InvoicePreviewCardState();
}

class _InvoicePreviewCardState extends State<InvoicePreviewCard> {
  late List<_FilaNota> _filas;

  @override
  void initState() {
    super.initState();
    _filas = widget.items.map(_FilaNota.new).toList();
    for (final fila in _filas) {
      fila.precio.text = _sugerido(fila.base.costo);
    }
  }

  @override
  void didUpdateWidget(covariant InvoicePreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.multiplier != widget.multiplier ||
        oldWidget.roundSalePrice != widget.roundSalePrice) {
      _recalcular();
    }
  }

  @override
  void dispose() {
    for (final fila in _filas) {
      fila.dispose();
    }
    super.dispose();
  }

  String _sugerido(double costo) {
    var precio = double.parse((costo * widget.multiplier).toStringAsFixed(2));
    if (widget.roundSalePrice && precio > 0) {
      precio = (precio * 2).ceil() / 2;
    }
    return precio.toStringAsFixed(2);
  }

  void _recalcular() {
    // didUpdateWidget ya va seguido de build: basta con actualizar los
    // controladores, sin un frame extra.
    for (final fila in _filas) {
      fila.precio.text = _sugerido(fila.base.costo);
    }
  }

  void _quitar(int index) {
    final fila = _filas.removeAt(index);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => fila.dispose());
  }

  void _guardar() {
    final items = _filas.map((fila) {
      final cantidad =
          double.tryParse(fila.cantidad.text.trim().replaceAll(',', '.')) ??
          fila.base.cantidad;
      final precio =
          double.tryParse(fila.precio.text.trim().replaceAll(',', '.')) ??
          fila.base.precioVenta;
      return fila.base.copyWith(cantidad: cantidad, precioVenta: precio);
    }).toList();
    widget.onGuardar(items);
  }

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentActual;
    final total = _filas.length;
    return GlassContainer(
      padding: const EdgeInsets.all(10),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: acento.withValues(alpha: 0.45),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.receipt_long_outlined, size: 18, color: acento),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Nota de proveedor · $total productos',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          GlassButton(
            key: const ValueKey('nota-guardar'),
            label: 'Guardar / Actualizar todos ($total)',
            icon: Icons.save_outlined,
            filled: true,
            tint: acento,
            foreground: AppTheme.onAccentActual,
            fontSize: 11,
            padding: const EdgeInsets.symmetric(vertical: 8),
            loading: widget.guardando,
            onPressed: total == 0 || widget.guardando ? null : _guardar,
          ),
          const SizedBox(height: 8),
          if (total == 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'No quedan renglones para guardar.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppTheme.mint),
              ),
            )
          else
            for (var i = 0; i < _filas.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _fila(_filas[i], i),
            ],
          if (widget.error != null) ...[
            const SizedBox(height: 6),
            Text(
              widget.error!,
              style: const TextStyle(fontSize: 11, color: AppTheme.danger),
            ),
          ],
        ],
      ),
    );
  }

  Widget _fila(_FilaNota fila, int index) {
    final sinPrecio = fila.precio.text.trim().isEmpty;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: const Color(0x801F3B40),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  fila.base.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GlassChip(
                label: fila.base.actualiza ? 'Actualiza stock' : 'Nuevo',
                icon: fila.base.actualiza
                    ? Icons.sync_rounded
                    : Icons.add_circle_outline_rounded,
                color: fila.base.actualiza
                    ? AppTheme.acentoLivestock
                    : AppTheme.sand,
                textColor: AppTheme.ivory,
                fontSize: 8.5,
              ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Costo ${fila.base.costo.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 10, color: AppTheme.mint),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Venta ×${widget.multiplier.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 8.5, color: AppTheme.mint),
                  ),
                ],
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _CampoNota(
                  fieldKey: ValueKey('nota-precio-$index'),
                  controller: fila.precio,
                  hint: 'Precio venta',
                  amber: sinPrecio,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 5),
              SizedBox(
                width: 54,
                child: _CampoNota(
                  fieldKey: ValueKey('nota-cantidad-$index'),
                  controller: fila.cantidad,
                  hint: 'Cant.',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              IconButton(
                key: ValueKey('nota-quitar-$index'),
                tooltip: 'Quitar',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: AppTheme.roseMuted,
                ),
                onPressed: () => _quitar(index),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilaNota {
  _FilaNota(NotaProveedorItem item)
    : base = item,
      precio = TextEditingController(),
      cantidad = TextEditingController(
        text: item.cantidad == item.cantidad.roundToDouble()
            ? item.cantidad.toInt().toString()
            : item.cantidad.toString(),
      );

  final NotaProveedorItem base;
  final TextEditingController precio;
  final TextEditingController cantidad;

  void dispose() {
    precio.dispose();
    cantidad.dispose();
  }
}

class _CampoNota extends StatelessWidget {
  const _CampoNota({
    required this.controller,
    required this.hint,
    this.fieldKey,
    this.amber = false,
    this.keyboardType,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final Key? fieldKey;
  final bool amber;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final borde = amber ? AppTheme.acentoHardware : AppTheme.glassBorder;
    return TextField(
      key: fieldKey,
      controller: controller,
      keyboardType: keyboardType,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 11.5, color: AppTheme.ivory),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          fontSize: 10,
          color: amber ? AppTheme.acentoHardware : AppTheme.mint,
        ),
        isDense: true,
        filled: true,
        fillColor: amber
            ? AppTheme.acentoHardware.withValues(alpha: 0.12)
            : const Color(0xCC1C3D42),
        contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: borde),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: borde),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: amber ? AppTheme.acentoHardware : AppTheme.sand,
          ),
        ),
      ),
    );
  }
}
