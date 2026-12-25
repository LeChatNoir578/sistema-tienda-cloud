import 'package:flutter/material.dart';

import '../models/producto.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'glass_container.dart';
import 'landscape_background.dart';

/// Tarjeta Crystal Glass de un producto con controles rápidos -1 / +1 / Editar.
class ProductCard extends StatelessWidget {
  const ProductCard({
    super.key,
    required this.producto,
    required this.ajustando,
    required this.onMenos,
    required this.onMas,
    this.onEditar,
    this.onAgregar,
    this.onAsignarCodigo,
    this.onEliminar,
    this.categorias = const <String>[],
    this.onCambiarCategoria,
    this.onCrearCategoria,
  });

  final Producto producto;
  final bool ajustando;
  final VoidCallback? onMenos;
  final VoidCallback? onMas;
  final VoidCallback? onEditar;

  /// Agrega el producto a la cuenta de cobro actual.
  final VoidCallback? onAgregar;

  /// Asigna/escanea un código de barras para este producto.
  final VoidCallback? onAsignarCodigo;

  /// Elimina el producto (el llamador pide confirmación antes).
  final VoidCallback? onEliminar;

  /// Categorías disponibles para el cambio rápido (incluye personalizadas).
  final List<String> categorias;

  /// Si se define, el badge de categoría abre el menú de cambio rápido.
  final ValueChanged<String>? onCambiarCategoria;

  /// Acción "+ Crear nueva categoría" del menú.
  final VoidCallback? onCrearCategoria;

  @override
  Widget build(BuildContext context) {
    final stockColor = AppTheme.stockColor(producto.cantidad);
    final specs = producto.especificacionesTexto;

    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      // Tarjeta repetida en lista: sin BackdropFilter ni sombra (GPU).
      blur: 0,
      showShadow: false,
      borderColor: const Color(0x99526A6F),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  producto.nombre,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                    letterSpacing: -0.2,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (onAgregar != null) ...[
                GlassIconButton(
                  icon: Icons.add_shopping_cart_rounded,
                  size: 36,
                  iconSize: 17,
                  color: AppTheme.sand,
                  tooltip: 'Agregar a la cuenta',
                  onPressed: ajustando ? null : onAgregar,
                ),
                const SizedBox(width: 6),
              ],
              if (onAsignarCodigo != null) ...[
                GlassIconButton(
                  icon: Icons.qr_code_scanner_rounded,
                  size: 36,
                  iconSize: 17,
                  color: (producto.codigoBarras == null ||
                          producto.codigoBarras!.trim().isEmpty)
                      ? AppTheme.amber
                      : AppTheme.mint,
                  tooltip: (producto.codigoBarras == null ||
                          producto.codigoBarras!.trim().isEmpty)
                      ? 'Asignar código de barras'
                      : 'Cambiar código de barras',
                  onPressed: ajustando ? null : onAsignarCodigo,
                ),
                const SizedBox(width: 6),
              ],
              if (onEditar != null) ...[
                GlassIconButton(
                  icon: Icons.edit_rounded,
                  size: 36,
                  iconSize: 17,
                  color: AppTheme.mint,
                  tooltip: 'Editar producto',
                  onPressed: ajustando ? null : onEditar,
                ),
                const SizedBox(width: 6),
              ],
              if (onEliminar != null) ...[
                GlassIconButton(
                  key: const ValueKey('producto-eliminar'),
                  icon: Icons.delete_outline_rounded,
                  size: 36,
                  iconSize: 17,
                  color: AppTheme.danger,
                  tooltip: 'Eliminar producto',
                  onPressed: ajustando ? null : onEliminar,
                ),
                const SizedBox(width: 6),
              ],
              GlassIcon(
                icon: producto.sinStock
                    ? Icons.remove_shopping_cart_outlined
                    : Icons.inventory_2_outlined,
                size: 36,
                iconSize: 17,
                color: stockColor,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              if (producto.faltaPrecio)
                const GlassChip(
                  label: 'Falta precio',
                  icon: Icons.warning_amber_rounded,
                  color: AppTheme.amber,
                  textColor: AppTheme.amber,
                  fontSize: 11,
                ),
              onCambiarCategoria == null
                  ? GlassChip(
                      label: producto.categoria,
                      icon: Icons.label_outline_rounded,
                      color: AppTheme.mint,
                      fontSize: 11,
                    )
                  : _CategoryBadge(
                      categoria: producto.categoria,
                      categorias: categorias,
                      onChanged: onCambiarCategoria!,
                      onCreate: onCrearCategoria,
                    ),
              if (producto.codigoBarras != null &&
                  producto.codigoBarras!.trim().isNotEmpty)
                GlassChip(
                  label: producto.codigoBarras!,
                  icon: Icons.qr_code_2_rounded,
                  color: AppTheme.mint,
                  fontSize: 11,
                )
              else
                const GlassChip(
                  label: 'Sin código',
                  icon: Icons.qr_code_scanner_rounded,
                  color: AppTheme.amber,
                  textColor: AppTheme.amber,
                  fontSize: 11,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Text(
              specs.isEmpty ? 'Sin especificaciones' : specs,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: AppTheme.mint.withValues(
                  alpha: specs.isEmpty ? 0.45 : 0.80,
                ),
                fontStyle: specs.isEmpty ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                formatMoney(producto.precioVenta),
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: producto.faltaPrecio ? AppTheme.amber : AppTheme.ivory,
                ),
              ),
              const Spacer(),
              GlassChip(
                // Informativo: no bloquea la venta.
                label: 'Stock ${producto.cantidad}',
                color: AppTheme.mint,
                textColor: AppTheme.mint,
                fontSize: 11,
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Container(
              height: 4,
              color: AppTheme.glassBorder,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: stockRatio(producto.cantidad),
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [stockColor, stockColor.withValues(alpha: 0.55)],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              GlassIconButton(
                icon: Icons.remove_rounded,
                size: 44,
                iconSize: 22,
                color: AppTheme.terracottaLight,
                tooltip: 'Quitar 1 unidad',
                onPressed: onMenos,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Center(
                  child: ajustando
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          'Stock ${producto.cantidad}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mint,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 8),
              GlassIconButton(
                icon: Icons.add_rounded,
                size: 44,
                iconSize: 22,
                color: AppTheme.emeraldGlow,
                tooltip: 'Agregar 1 unidad',
                onPressed: onMas,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Badge de categoría interactivo: abre un menú ligero (sin blur) para
/// mover el producto de categoría sin recargar la lista.
class _CategoryBadge extends StatelessWidget {
  const _CategoryBadge({
    required this.categoria,
    required this.categorias,
    required this.onChanged,
    this.onCreate,
  });

  final String categoria;
  final List<String> categorias;
  final ValueChanged<String> onChanged;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final opciones = [...categorias];
    if (!opciones.contains(categoria)) {
      opciones.insert(0, categoria);
    }

    return PopupMenuButton<String>(
      tooltip: 'Cambiar categoría',
      // Fondo sólido translúcido: sin BackdropFilter para no perder fluidez.
      color: const Color(0xF21C3D42),
      elevation: 8,
      constraints: const BoxConstraints(minWidth: 210, maxWidth: 300),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0x99526A6F)),
      ),
      onSelected: (valor) {
        if (valor == '__crear__') {
          onCreate?.call();
        } else {
          onChanged(valor);
        }
      },
      itemBuilder: (context) => [
        for (final opcion in opciones)
          PopupMenuItem<String>(
            value: opcion,
            height: 42,
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  child: opcion == categoria
                      ? const Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: AppTheme.sand,
                        )
                      : null,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    opcion,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: opcion == categoria
                          ? AppTheme.sand
                          : AppTheme.sandLight,
                      fontWeight: opcion == categoria
                          ? FontWeight.w800
                          : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '__crear__',
          height: 44,
          child: Row(
            children: [
              Icon(
                Icons.add_circle_outline_rounded,
                size: 17,
                color: AppTheme.sand,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '+ Crear nueva categoría',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.sand,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: AppTheme.mint.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.mint.withValues(alpha: 0.30)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.label_outline_rounded,
              size: 13,
              color: AppTheme.mint,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                categoria,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.sandLight,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(
              Icons.keyboard_arrow_down_rounded, // ⌄
              size: 15,
              color: AppTheme.sand,
            ),
          ],
        ),
      ),
    );
  }
}
