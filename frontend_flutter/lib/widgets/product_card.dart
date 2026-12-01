import 'package:flutter/material.dart';

import '../models/producto.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'glass_container.dart';
import 'landscape_background.dart';

/// Tarjeta Crystal Glass de un producto con controles rápidos -1 / +1.
class ProductCard extends StatelessWidget {
  const ProductCard({
    super.key,
    required this.producto,
    required this.ajustando,
    required this.onMenos,
    required this.onMas,
  });

  final Producto producto;
  final bool ajustando;
  final VoidCallback? onMenos;
  final VoidCallback? onMas;

  @override
  Widget build(BuildContext context) {
    final stockColor = AppTheme.stockColor(producto.cantidad);
    final specs = producto.especificacionesTexto;

    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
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
                  ),
                ),
              ),
              const SizedBox(width: 8),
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
              GlassChip(
                label: producto.categoria,
                icon: Icons.label_outline_rounded,
              ),
              if (producto.codigoBarras != null)
                GlassChip(
                  label: producto.codigoBarras!,
                  icon: Icons.qr_code_2_rounded,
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
                color: Colors.white.withValues(
                  alpha: specs.isEmpty ? 0.40 : 0.64,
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
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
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
              color: Colors.white.withValues(alpha: 0.10),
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
                size: 38,
                iconSize: 18,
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
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: stockColor,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 8),
              GlassIconButton(
                icon: Icons.add_rounded,
                size: 38,
                iconSize: 18,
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
