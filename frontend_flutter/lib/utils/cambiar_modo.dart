import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Pregunta el modo de negocio (Tienda, Comida o Ganado) y lo cambia.
///
/// Devuelve el nuevo modo (`retail`/`food`/`livestock`) o `null` si se
/// canceló o falló. Quien llama decide a qué pantalla navegar.
Future<String?> cambiarModoNegocio(BuildContext context, ApiService api) async {
  if (!ApiConfig.isSuperAdmin) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El tipo de negocio solo lo puede cambiar soporte '
            '(Super Administrador).',
          ),
        ),
      );
    }
    return null;
  }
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
            modo: 'retail',
            icon: Icons.storefront_outlined,
            label: 'Modo ${modoNombre('retail')} (Abarrotes)',
            selected: actual == 'retail',
            onTap: () => Navigator.of(context).pop('retail'),
          ),
          const SizedBox(height: 8),
          _ModoOpcion(
            modo: 'food',
            icon: Icons.restaurant_outlined,
            label: 'Modo ${modoNombre('food')} (Restaurante)',
            selected: actual == 'food',
            onTap: () => Navigator.of(context).pop('food'),
          ),
          const SizedBox(height: 8),
          _ModoOpcion(
            modo: 'livestock',
            icon: Icons.pets_outlined,
            label: 'Modo Ganado / Rancho',
            selected: actual == 'livestock',
            onTap: () => Navigator.of(context).pop('livestock'),
          ),
          const SizedBox(height: 8),
          _ModoOpcion(
            modo: 'hardware',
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
    required this.modo,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Modo al que representa: define su acento 20%.
  final String modo;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.accentForMode(modo)
              : const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? AppTheme.accentForMode(modo)
                : AppTheme.glassBorder,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 24,
              color: selected ? AppTheme.onAccentForMode(modo) : AppTheme.sand,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? AppTheme.onAccentForMode(modo)
                      : AppTheme.ivory,
                ),
              ),
            ),
            if (selected)
              Icon(
                Icons.check_rounded,
                size: 20,
                color: AppTheme.onAccentForMode(modo),
              ),
          ],
        ),
      ),
    );
  }
}

/// Texto del modo para encabezados, adaptado al país de la tienda.
String modoNombre(String modo) =>
    CountryConfig.byCode(AppSettings.country).labels.forBusinessMode(modo);
