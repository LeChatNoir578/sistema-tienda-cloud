import 'package:flutter/material.dart';

import '../models/asistente.dart';
import '../models/producto.dart';
import '../models/cuenta.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/voice_order_parser.dart';
import 'assistant_bridge.dart';

/// Ejecuta en orden las acciones que devolvió el asistente.
Future<void> ejecutarAcciones(
  BuildContext context,
  List<AssistantAction> acciones,
) async {
  for (final accion in acciones) {
    if (!context.mounted) return;
    await ejecutarAccion(context, accion);
  }
}

CuentaItem? _itemPorConsulta(Cuenta cuenta, String? consulta) {
  if (cuenta.items.isEmpty) return null;
  if ((consulta ?? '').trim().isEmpty) return cuenta.items.last;
  final producto = buscarProductoDictado(
    consulta!,
    cuenta.items.map((item) => item.producto).toList(),
  );
  if (producto == null) return null;
  for (final item in cuenta.items) {
    if (item.producto.id == producto.id) return item;
  }
  return null;
}

Future<bool> _confirmar(
  BuildContext context,
  String pregunta,
  String aceptar,
) async {
  final respuesta = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text(pregunta),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(aceptar),
        ),
      ],
    ),
  );
  return respuesta ?? false;
}

void _avisar(BuildContext context, String mensaje) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(mensaje)));
}

/// Busca el producto en el catálogo local y, si no está, en el backend.
Future<Producto?> _resolverProducto(
  AssistantContexto contexto,
  String? consulta,
) async {
  final query = (consulta ?? '').trim();
  if (query.isEmpty) return null;

  final catalogo = contexto.catalogo();
  final local = buscarProductoDictado(query, catalogo);
  if (local != null) return local;

  try {
    final encontrados = await contexto.api.getProductos(q: query);
    if (encontrados.isEmpty) return null;
    final producto = encontrados.first;
    if (!catalogo.any((p) => p.id == producto.id)) {
      catalogo.add(producto);
    }
    return producto;
  } catch (_) {
    return null;
  }
}

/// Ejecuta una acción sobre el carrito/pantalla actual. `true` si aplicó.
Future<bool> ejecutarAccion(
  BuildContext context,
  AssistantAction accion,
) async {
  final contexto = AssistantBridge.instance.actual;
  if (contexto == null) return false;

  final cuenta = contexto.cuenta;
  final catalogo = contexto.catalogo();
  var aplicada = true;

  switch (accion.type) {
    case 'add_to_cart':
      final producto = await _resolverProducto(
        contexto,
        accion.productQuery,
      );
      if (producto == null) {
        if (context.mounted) {
          _avisar(context, 'No encontré "${accion.productQuery ?? ''}".');
        }
        return false;
      }
      cuenta.agregar(producto, cantidad: accion.quantity);
    case 'remove_from_cart':
      final item = _itemPorConsulta(cuenta, accion.productQuery);
      if (item == null) {
        _avisar(context, 'No está en la cuenta.');
        return false;
      }
      cuenta.quitar(item);
    case 'update_qty':
      final item = _itemPorConsulta(cuenta, accion.productQuery);
      if (item == null) {
        return false;
      }
      cuenta.fijarCantidad(item, accion.quantity);
    case 'search_product':
      contexto.buscar?.call(accion.productQuery ?? '');
    case 'clear_cart':
      if (cuenta.vacia) {
        return false;
      }
      if (!await _confirmar(context, '¿Vaciar la cuenta?', 'Sí, vaciar')) {
        return false;
      }
      cuenta.limpiar();
    case 'sort_cart':
      cuenta.ordenar(accion.sortBy ?? 'name');
    case 'update_price':
      final producto = await _resolverProducto(
        contexto,
        accion.productQuery,
      );
      final precio = accion.newPrice;
      if (producto == null || precio == null) {
        if (context.mounted) {
          _avisar(
            context,
            'No encontré el producto para cambiar el precio.',
          );
        }
        return false;
      }
      if (!context.mounted) {
        return false;
      }
      if (!await _confirmar(
        context,
        '¿Cambiar el precio de ${producto.nombre} a ${formatMoney(precio)}?',
        'Sí, cambiar',
      )) {
        return false;
      }
      if (!context.mounted) {
        return false;
      }
      try {
        final actualizado = await contexto.api.actualizarProducto(
          producto.id,
          precioVenta: precio,
        );
        final index = catalogo.indexWhere((p) => p.id == actualizado.id);
        if (index >= 0) {
          catalogo[index] = actualizado;
        }
        cuenta.sincronizar(actualizado);
        if (context.mounted) {
          _avisar(context, 'Precio actualizado.');
        }
      } catch (_) {
        if (context.mounted) {
          _avisar(context, 'No se pudo cambiar el precio.');
        }
        return false;
      }
    case 'open_checkout':
      contexto.abrirCobro?.call();
    default:
      aplicada = false;
  }

  if (aplicada) {
    for (final c in AssistantBridge.instance.todos) {
      c.refrescar();
    }
  }
  return aplicada;
}
