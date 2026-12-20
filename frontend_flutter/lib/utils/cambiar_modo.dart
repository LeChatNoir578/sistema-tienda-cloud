import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Pregunta y cambia entre Modo Tienda y Modo Comida.
///
/// Devuelve el nuevo modo (`retail`/`food`) o `null` si se canceló o falló.
Future<String?> cambiarModoNegocio(BuildContext context, ApiService api) async {
  final actual = ApiConfig.businessMode;
  final nuevo = actual == 'food' ? 'retail' : 'food';
  final destino = nuevo == 'food' ? 'Modo Comida' : 'Modo Tienda';

  final confirmar = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text('¿Cambiar a $destino?'),
      content: Text(
        nuevo == 'food'
            ? 'Verás el menú, las cuentas de mesas y la cocina. Tus datos de tienda no se borran.'
            : 'Verás el inventario y el cobro por escáner. Tus cuentas de comida no se borran.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text('Sí, cambiar'),
        ),
      ],
    ),
  );
  if (confirmar != true) {
    return null;
  }

  try {
    final modo = await api.cambiarModoNegocio(nuevo);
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
