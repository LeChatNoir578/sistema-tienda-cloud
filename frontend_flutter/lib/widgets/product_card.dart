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
  });

  final Producto producto;
  final bool ajustando;
  final VoidCallback? onMenos;
  final VoidCallback? onMas;
  final VoidCallback? onEditar;

  /// Agrega el producto a la cuenta de cobro actual.
  final VoidCallback? onAgregar;

  @override
  Widget build(BuildContext context) {
    final stockColor = AppTheme.stockColor(producto.cantidad);
    final specs = producto.especificacionesTexto;

    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      // Tarjeta repetida en lista: sin BackdropFilter (costo alto en móvil).
      blur: 0,
      borderColor: const Color(0x595B5A66),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xCC262C3E), Color(0xB3262C3E)],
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
              GlassChip(
                label: producto.categoria,
                icon: Icons.label_outline_rounded,
                color: AppTheme.mint,
                fontSize: 11,
              ),
              if (producto.codigoBarras != null)
                GlassChip(
                  label: producto.codigoBarras!,
                  icon: Icons.qr_code_2_rounded,
                  color: AppTheme.mint,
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
                label: '${producto.cantidad} u.',
                color: stockColor,
                textColor: stockColor,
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
                          producto.sinStock
                              ? 'Sin existencias'
                              : 'Stock ${producto.cantidad}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: stockColor,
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
