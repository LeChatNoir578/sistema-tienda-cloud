import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../models/asistente.dart';
import '../theme/app_theme.dart';
import 'glass_button.dart';
import 'glass_container.dart';

/// Tarjeta visual de confirmación para una o varias acciones propuestas por
/// la IA. Nada se guarda en MongoDB hasta pulsar **Confirmar**.
///
/// Los registros de productos se pueden editar en línea (nombre, cantidad y
/// precio) antes de confirmar; el resto de acciones encadenadas se muestran
/// como una lista legible con su resumen.
class ActionPreviewCard extends StatefulWidget {
  const ActionPreviewCard({
    super.key,
    required this.actions,
    required this.onGuardar,
    required this.onCancelar,
    this.guardando = false,
    this.error,
  });

  final List<AgentAction> actions;
  final ValueChanged<List<AgentAction>> onGuardar;
  final VoidCallback onCancelar;
  final bool guardando;
  final String? error;

  @override
  State<ActionPreviewCard> createState() => _ActionPreviewCardState();
}

class _ActionPreviewCardState extends State<ActionPreviewCard> {
  late List<_FilaAccion> _filas;

  @override
  void initState() {
    super.initState();
    _filas = widget.actions.map(_FilaAccion.new).toList();
  }

  @override
  void didUpdateWidget(covariant ActionPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.actions, widget.actions)) {
      for (final fila in _filas) {
        fila.dispose();
      }
      _filas = widget.actions.map(_FilaAccion.new).toList();
    }
  }

  @override
  void dispose() {
    for (final fila in _filas) {
      fila.dispose();
    }
    super.dispose();
  }

  void _quitar(int index) {
    final fila = _filas.removeAt(index);
    setState(() {});
    // Se libera después del frame para no dejar un TextField con un
    // controlador ya destruido durante la reconstrucción.
    WidgetsBinding.instance.addPostFrameCallback((_) => fila.dispose());
  }

  void _guardar() {
    widget.onGuardar(_filas.map((f) => f.aAccion()).toList());
  }

  String _tr(String es, String en, String ur) => switch (AppSettings.language) {
    'en' => en,
    'ur' => ur,
    _ => es,
  };

  String get _titulo {
    final total = _filas.length;
    return _tr(
      'Acciones a ejecutar ($total)',
      'Actions to run ($total)',
      'کیے جانے والے اقدامات ($total)',
    );
  }

  IconData _icono(String tipo) => switch (tipo) {
    'create_category' => Icons.category_rounded,
    'create_shelf' => Icons.shelves,
    'update_stock' => Icons.inventory_2_outlined,
    'register_sale' => Icons.point_of_sale_rounded,
    'add_debt' => Icons.person_add_alt_1_rounded,
    'create_livestock' => Icons.pets_rounded,
    'query_summary' => Icons.query_stats_rounded,
    'calculate' => Icons.calculate_rounded,
    _ => Icons.edit_note_rounded,
  };

  String _resumen(AgentAction accion) {
    final resumen = accion.summary.trim();
    if (resumen.isNotEmpty) return resumen;
    final nombre = accion.name.trim();
    switch (accion.type) {
      case 'create_category':
        return _tr(
          'Crear categoría: $nombre',
          'Create category: $nombre',
          'زمرہ بنائیں: $nombre',
        );
      case 'create_shelf':
        return _tr(
          'Crear anaquel: $nombre',
          'Create shelf: $nombre',
          'شیلف بنائیں: $nombre',
        );
      case 'update_stock':
        return _tr(
          'Ajustar stock: $nombre',
          'Adjust stock: $nombre',
          'اسٹاک بدلیں: $nombre',
        );
      case 'register_sale':
        return _tr('Registrar venta', 'Register sale', 'فروخت درج کریں');
      case 'add_debt':
        return _tr(
          'Anotar fiado: $nombre',
          'Add debt: $nombre',
          'ادھار درج کریں: $nombre',
        );
      case 'create_livestock':
        return _tr(
          'Registrar animal: $nombre',
          'Add livestock: $nombre',
          'جانور شامل کریں: $nombre',
        );
      case 'create_product':
        return _tr(
          'Crear producto: $nombre',
          'Create product: $nombre',
          'پروڈکٹ بنائیں: $nombre',
        );
      default:
        return accion.type;
    }
  }

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentActual;
    final total = _filas.length;
    return GlassContainer(
      key: const ValueKey('action-preview-card'),
      padding: const EdgeInsets.all(10),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: acento.withValues(alpha: 0.55),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.playlist_add_check_rounded, size: 18, color: acento),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _titulo,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
          if (total == 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                _tr(
                  'No quedan acciones por confirmar.',
                  'No actions left to confirm.',
                  'تصدیق کے لیے کوئی اقدام باقی نہیں۔',
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppTheme.mint),
              ),
            )
          else ...[
            const SizedBox(height: 8),
            for (var i = 0; i < _filas.length; i++) ...[
              if (i > 0) const SizedBox(height: 5),
              _fila(_filas[i], i),
            ],
          ],
          if (widget.error != null) ...[
            const SizedBox(height: 6),
            Text(
              widget.error!,
              style: const TextStyle(fontSize: 11, color: AppTheme.danger),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: KeyedSubtree(
                  key: const ValueKey('acciones-cancelar'),
                  child: GlassButton(
                    key: const ValueKey('lote-cancelar'),
                    label: widget.guardando
                        ? _tr('Cancelar espera', 'Cancel wait', 'انتظار منسوخ کریں')
                        : _tr('Cancelar', 'Cancel', 'منسوخ کریں'),
                    icon: Icons.close_rounded,
                    expanded: true,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 11,
                    ),
                    // Nunca se bloquea: permite abortar la espera si el servidor tarda.
                    onPressed: widget.onCancelar,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: KeyedSubtree(
                  key: const ValueKey('acciones-confirmar'),
                  child: GlassButton(
                    key: const ValueKey('lote-guardar'),
                    label: _tr('Confirmar', 'Confirm', 'تصدیق کریں'),
                    icon: Icons.check_rounded,
                    filled: true,
                    tint: acento,
                    foreground: AppTheme.onAccentActual,
                    expanded: true,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 11,
                    ),
                    loading: widget.guardando,
                    onPressed: total == 0 || widget.guardando ? null : _guardar,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fila(_FilaAccion fila, int index) {
    final tipo = fila.base.type;
    if (tipo == 'create_product' || tipo == 'create_menu_item') {
      return _filaProducto(fila, index);
    }
    final acento = AppTheme.accentActual;
    return Row(
      key: ValueKey('accion-fila-$index'),
      children: [
        Icon(_icono(tipo), size: 17, color: acento),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            _resumen(fila.base),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.ivory,
            ),
          ),
        ),
        IconButton(
          key: ValueKey('acciones-quitar-$index'),
          tooltip: _tr('Quitar', 'Remove', 'ہٹائیں'),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          padding: EdgeInsets.zero,
          icon: const Icon(
            Icons.close_rounded,
            size: 16,
            color: AppTheme.roseMuted,
          ),
          onPressed: () => _quitar(index),
        ),
      ],
    );
  }

  Widget _filaProducto(_FilaAccion fila, int index) {
    final sinNombre = fila.nombre.text.trim().isEmpty;
    final sinCantidad = fila.cantidad.text.trim().isEmpty;
    final sinPrecio = fila.precio.text.trim().isEmpty;
    return Row(
      key: ValueKey('accion-fila-$index'),
      children: [
        Expanded(
          flex: 4,
          child: _CampoRapido(
            fieldKey: ValueKey('lote-nombre-$index'),
            controller: fila.nombre,
            hint: _tr('Nombre', 'Name', 'نام'),
            amber: sinNombre,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(width: 4),
        SizedBox(
          width: 46,
          child: _CampoRapido(
            fieldKey: ValueKey('lote-cantidad-$index'),
            controller: fila.cantidad,
            hint: _tr('Cant.', 'Qty', 'تعداد'),
            amber: sinCantidad,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(width: 4),
        SizedBox(
          width: 62,
          child: _CampoRapido(
            fieldKey: ValueKey('lote-precio-$index'),
            controller: fila.precio,
            hint: _tr('Precio', 'Price', 'قیمت'),
            amber: sinPrecio,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
          ),
        ),
        IconButton(
          key: ValueKey('lote-quitar-$index'),
          tooltip: _tr('Quitar', 'Remove', 'ہٹائیں'),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          padding: EdgeInsets.zero,
          icon: const Icon(
            Icons.close_rounded,
            size: 16,
            color: AppTheme.roseMuted,
          ),
          onPressed: () => _quitar(index),
        ),
      ],
    );
  }
}

class _FilaAccion {
  _FilaAccion(AgentAction accion)
    : base = accion,
      nombre = TextEditingController(text: accion.name),
      cantidad = TextEditingController(
        text: accion.quantity == accion.quantity.roundToDouble()
            ? accion.quantity.toInt().toString()
            : accion.quantity.toString(),
      ),
      precio = TextEditingController(
        text: accion.price == null
            ? ''
            : (accion.price == accion.price!.roundToDouble()
                  ? accion.price!.toInt().toString()
                  : accion.price!.toString()),
      ),
      peso = TextEditingController(
        text: accion.weightKg == null ? '' : accion.weightKg!.toString(),
      );

  final AgentAction base;
  final TextEditingController nombre;
  final TextEditingController cantidad;
  final TextEditingController precio;
  final TextEditingController peso;

  AgentAction aAccion() {
    final nombreLimpio = nombre.text.trim();
    final precioTexto = precio.text.trim().replaceAll(',', '.');
    final precioValor = precioTexto.isEmpty
        ? null
        : double.tryParse(precioTexto);
    final cantidadValor =
        double.tryParse(cantidad.text.trim().replaceAll(',', '.')) ?? 1;
    final faltantes = <String>[
      if (nombreLimpio.isEmpty) 'name',
      if (precioValor == null && base.type == 'create_product') 'price',
    ];
    return base.copyWith(
      name: nombreLimpio,
      quantity: cantidadValor,
      price: precioValor,
      limpiarPrecio: precioValor == null,
      missingFields: faltantes,
    );
  }

  void dispose() {
    nombre.dispose();
    cantidad.dispose();
    precio.dispose();
    peso.dispose();
  }
}

class _CampoRapido extends StatelessWidget {
  const _CampoRapido({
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
