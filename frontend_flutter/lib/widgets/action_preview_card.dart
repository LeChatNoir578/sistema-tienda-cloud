import 'package:flutter/material.dart';

import '../models/asistente.dart';
import '../theme/app_theme.dart';
import 'glass_button.dart';
import 'glass_container.dart';

/// Tarjeta editable para confirmar un lote de registros detectados por IA.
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
  late List<_FilaEditable> _filas;

  @override
  void initState() {
    super.initState();
    _filas = widget.actions.map(_FilaEditable.new).toList();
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

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentActual;
    final total = _filas.length;
    return GlassContainer(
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
                  'Detecté $total registros',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              GlassButton(
                key: const ValueKey('lote-guardar'),
                label: total == 1 ? 'Guardar (1)' : 'Guardar todos ($total)',
                icon: Icons.save_outlined,
                filled: true,
                tint: acento,
                foreground: AppTheme.onAccentActual,
                expanded: false,
                fontSize: 11,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                loading: widget.guardando,
                onPressed: total == 0 || widget.guardando ? null : _guardar,
              ),
            ],
          ),
          if (total == 0)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'No quedan registros en el lote.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppTheme.mint),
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
          const SizedBox(height: 2),
          TextButton(
            onPressed: widget.guardando ? null : widget.onCancelar,
            child: const Text(
              'Cancelar lote',
              style: TextStyle(fontSize: 11.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fila(_FilaEditable fila, int index) {
    final sinNombre = fila.nombre.text.trim().isEmpty;
    final sinCantidad = fila.cantidad.text.trim().isEmpty;
    final sinPrecio = fila.precio.text.trim().isEmpty;
    return Row(
      children: [
        Expanded(
          flex: 4,
          child: _CampoRapido(
            fieldKey: ValueKey('lote-nombre-$index'),
            controller: fila.nombre,
            hint: 'Nombre',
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
            hint: 'Cant.',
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
            hint: 'Precio',
            amber: sinPrecio,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
          ),
        ),
        IconButton(
          key: ValueKey('lote-quitar-$index'),
          tooltip: 'Quitar',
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

class _FilaEditable {
  _FilaEditable(AgentAction accion)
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
      );

  final AgentAction base;
  final TextEditingController nombre;
  final TextEditingController cantidad;
  final TextEditingController precio;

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
      if (precioValor == null) 'price',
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
