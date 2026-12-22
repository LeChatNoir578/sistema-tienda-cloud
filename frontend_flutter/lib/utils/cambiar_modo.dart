import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Pregunta el modo de negocio (Tienda, Comida o Ganado) y lo cambia.
///
/// Devuelve el nuevo modo (`retail`/`food`/`livestock`) o `null` si se
/// canceló o falló. Quien llama decide a qué pantalla navegar.
Future<String?> cambiarModoNegocio(BuildContext context, ApiService api) async {
  final actual = ApiConfig.businessMode;
  final elegido = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: const Text('Modo de negocio'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ModoOpcion(
            icon: Icons.storefront_outlined,
            label: 'Modo Tienda (Abarrotes)',
            selected: actual == 'retail',
            onTap: () => Navigator.of(context).pop('retail'),
          ),
          const SizedBox(height: 8),
          _ModoOpcion(
            icon: Icons.restaurant_outlined,
            label: 'Modo Comida (Restaurante)',
            selected: actual == 'food',
            onTap: () => Navigator.of(context).pop('food'),
          ),
          const SizedBox(height: 8),
          _ModoOpcion(
            icon: Icons.pets_outlined,
            label: 'Modo Ganado / Rancho',
            selected: actual == 'livestock',
            onTap: () => Navigator.of(context).pop('livestock'),
          ),
          const SizedBox(height: 8),
          _ModoOpcion(
            icon: Icons.handyman_outlined,
            label: 'Modo Ferretería',
            selected: actual == 'hardware',
            onTap: () => Navigator.of(context).pop('hardware'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );

  if (elegido == null || elegido == actual) {
    return null;
  }

  try {
    final modo = await api.cambiarModoNegocio(elegido);
    await ApiConfig.setBusinessMode(modo);
    return modo;
  } on ApiException catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    }
    return null;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo cambiar el modo.')),
      );
    }
    return null;
  }
}

/// Se usa en el selector: mantiene un tamaño táctil grande.
class _ModoOpcion extends StatelessWidget {
  const _ModoOpcion({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.sand.withValues(alpha: 0.92)
              : const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.sand : AppTheme.glassBorder,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 24,
              color: selected ? AppTheme.velvetBlack : AppTheme.sand,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? AppTheme.velvetBlack : AppTheme.ivory,
                ),
              ),
            ),
            if (selected)
              Icon(Icons.check_rounded, size: 20, color: AppTheme.velvetBlack),
          ],
        ),
      ),
    );
  }
}

/// Texto del modo para encabezados.
String modoNombre(String modo) => switch (modo) {
  'food' => 'Comida',
  'livestock' => 'Ganado / Rancho',
  _ => 'Tienda',
};
