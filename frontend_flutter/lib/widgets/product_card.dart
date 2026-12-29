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
    // En grillas estrechas de tablet/laptop se usa una variante compacta sin
    // chips ni filas largas; en móvil (tarjetas anchas) se conserva el layout
    // original exacto.
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth < 300 ? _buildCompacto() : _buildCompleto(),
    );
  }

  Widget _buildCompacto() {
    final stockColor = AppTheme.stockColor(producto.cantidad);
    final specs = producto.especificacionesTexto;
    final botones = <Widget>[
      if (onAgregar != null)
        GlassIconButton(
          icon: Icons.add_shopping_cart_rounded,
          size: 30,
          iconSize: 14,
          color: AppTheme.sand,
          tooltip: 'Agregar a la cuenta',
          onPressed: ajustando ? null : onAgregar,
        ),
      if (onAsignarCodigo != null)
        GlassIconButton(
          icon: Icons.qr_code_scanner_rounded,
          size: 30,
          iconSize: 14,
          color: (producto.barcode == null || producto.barcode!.trim().isEmpty)
              ? AppTheme.amber
              : AppTheme.mint,
          tooltip:
              (producto.barcode == null || producto.barcode!.trim().isEmpty)
              ? 'Asignar código de barras'
              : 'Cambiar código de barras',
          onPressed: ajustando ? null : onAsignarCodigo,
        ),
      if (onEditar != null)
        GlassIconButton(
          icon: Icons.edit_rounded,
          size: 30,
          iconSize: 14,
          color: AppTheme.mint,
          tooltip: 'Editar producto',
          onPressed: ajustando ? null : onEditar,
        ),
      if (onEliminar != null)
        GlassIconButton(
          key: const ValueKey('producto-eliminar'),
          icon: Icons.delete_outline_rounded,
          size: 30,
          iconSize: 14,
          color: AppTheme.danger,
          tooltip: 'Eliminar producto',
          onPressed: ajustando ? null : onEliminar,
        ),
      if (onCambiarCategoria != null)
        PopupMenuButton<String>(
          tooltip: 'Cambiar categoría',
          padding: EdgeInsets.zero,
          color: const Color(0xF21C3D42),
          onSelected: onCambiarCategoria,
          itemBuilder: (context) => [
            for (final categoria in categorias)
              PopupMenuItem<String>(value: categoria, child: Text(categoria)),
          ],
          child: Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xCC1F3B40),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppTheme.glassBorder),
            ),
            child: const Icon(
              Icons.label_outline_rounded,
              size: 14,
              color: AppTheme.mint,
            ),
          ),
        ),
      GlassIcon(
        icon: producto.sinStock
            ? Icons.remove_shopping_cart_outlined
            : Icons.inventory_2_outlined,
        size: 30,
        iconSize: 14,
        color: stockColor,
      ),
    ];

    return GlassContainer(
      padding: const EdgeInsets.all(8),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: const Color(0x99526A6F),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            producto.nombre,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              height: 1.15,
              color: AppTheme.ivory,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(spacing: 4, runSpacing: 4, children: botones),
          const SizedBox(height: 4),
          if (specs.isNotEmpty)
            Text(
              specs,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: AppTheme.mint),
            ),
          const SizedBox(height: 4),
          Text(
            formatMoney(producto.precioVenta),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: producto.faltaPrecio ? AppTheme.amber : AppTheme.ivory,
            ),
          ),
          Text(
            'Stock ${producto.cantidad}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: stockColor,
            ),
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Container(
              height: 3,
              color: AppTheme.glassBorder,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: stockRatio(producto.cantidad),
                child: Container(color: stockColor),
              ),
            ),
          ),
          const Spacer(),
          Row(
            children: [
              GlassIconButton(
                icon: Icons.remove_rounded,
                size: 32,
                iconSize: 16,
                color: AppTheme.terracottaLight,
                tooltip: 'Quitar 1 unidad',
                onPressed: onMenos,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Center(
                  child: ajustando
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          '${producto.cantidad}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mint,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 4),
              GlassIconButton(
                icon: Icons.add_rounded,
                size: 32,
                iconSize: 16,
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

  Widget _buildCompleto() {
    final stockColor = AppTheme.stockColor(producto.cantidad);
    final specs = producto.especificacionesTexto;
    final botones = <Widget>[
      if (onAgregar != null)
        GlassIconButton(
          icon: Icons.add_shopping_cart_rounded,
          size: 36,
          iconSize: 17,
          color: AppTheme.sand,
          tooltip: 'Agregar a la cuenta',
          onPressed: ajustando ? null : onAgregar,
        ),
      if (onAsignarCodigo != null)
        GlassIconButton(
          icon: Icons.qr_code_scanner_rounded,
          size: 36,
          iconSize: 17,
          color: (producto.barcode == null || producto.barcode!.trim().isEmpty)
              ? AppTheme.amber
              : AppTheme.mint,
          tooltip:
              (producto.barcode == null || producto.barcode!.trim().isEmpty)
              ? 'Asignar código de barras'
              : 'Cambiar código de barras',
          onPressed: ajustando ? null : onAsignarCodigo,
        ),
      if (onEditar != null)
        GlassIconButton(
          icon: Icons.edit_rounded,
          size: 36,
          iconSize: 17,
          color: AppTheme.mint,
          tooltip: 'Editar producto',
          onPressed: ajustando ? null : onEditar,
        ),
      if (onEliminar != null)
        GlassIconButton(
          key: const ValueKey('producto-eliminar'),
          icon: Icons.delete_outline_rounded,
          size: 36,
          iconSize: 17,
          color: AppTheme.danger,
          tooltip: 'Eliminar producto',
          onPressed: ajustando ? null : onEliminar,
        ),
      GlassIcon(
        icon: producto.sinStock
            ? Icons.remove_shopping_cart_outlined
            : Icons.inventory_2_outlined,
        size: 36,
        iconSize: 17,
        color: stockColor,
      ),
    ];
    final titulo = Text(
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
    );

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
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 300) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titulo,
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: botones),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: titulo),
                  const SizedBox(width: 8),
                  for (var i = 0; i < botones.length; i++) ...[
                    botones[i],
                    if (i < botones.length - 1) const SizedBox(width: 6),
                  ],
                ],
              );
            },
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
              if (producto.barcode != null &&
                  producto.barcode!.trim().isNotEmpty)
                GlassChip(
                  label: producto.barcode!,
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
                      ? Icon(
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
        PopupMenuItem<String>(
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
                style: TextStyle(
                  color: AppTheme.sandLight,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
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
