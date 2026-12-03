import 'dart:math' as math;

import 'producto.dart';

/// Un producto con la cantidad que se va a cobrar en la cuenta actual.
class CuentaItem {
  CuentaItem({required this.producto, this.cantidad = 1});

  Producto producto;
  int cantidad;

  /// Unidades disponibles en el inventario según la última lectura.
  int get disponible => producto.cantidad;

  double get subtotal => producto.precioVenta * cantidad;
}

/// Cuenta de cobro (carrito): renglones y restas listos para la factura.
class Cuenta {
  final List<CuentaItem> _items = <CuentaItem>[];
  final List<Deduccion> _deducciones = <Deduccion>[];

  List<CuentaItem> get items => List<CuentaItem>.unmodifiable(_items);

  List<Deduccion> get deducciones => List<Deduccion>.unmodifiable(_deducciones);

  bool get vacia => _items.isEmpty;

  bool get sinRestas => _deducciones.isEmpty;

  int get renglones => _items.length;

  int get unidades =>
      _items.fold<int>(0, (total, item) => total + item.cantidad);

  /// Suma de los productos agregados, antes de las restas.
  double get subtotal =>
      _items.fold<double>(0, (total, item) => total + item.subtotal);

  double get totalDeducciones =>
      _deducciones.fold<double>(0, (total, resta) => total + resta.monto);

  /// Total final a pagar: nunca queda en negativo.
  double get total => math.max(subtotal - totalDeducciones, 0);

  CuentaItem? itemDe(String productoId) {
    for (final item in _items) {
      if (item.producto.id == productoId) {
        return item;
      }
    }
    return null;
  }

  int cantidadDe(String productoId) => itemDe(productoId)?.cantidad ?? 0;

  /// Agrega unidades respetando las existencias disponibles.
  ///
  /// Devuelve `false` si el producto no tiene stock suficiente para sumar la
  /// cantidad solicitada.
  bool agregar(Producto producto, {int cantidad = 1}) {
    if (cantidad <= 0) {
      return false;
    }
    final item = itemDe(producto.id);
    final actual = item?.cantidad ?? 0;
    if (actual + cantidad > producto.cantidad) {
      return false;
    }
    if (item == null) {
      _items.add(CuentaItem(producto: producto, cantidad: cantidad));
    } else {
      item
        ..producto = producto
        ..cantidad = actual + cantidad;
    }
    return true;
  }

  /// Suma una unidad a un renglón existente. `false` si ya no hay existencias.
  bool sumar(CuentaItem item) {
    if (item.cantidad >= item.disponible) {
      return false;
    }
    item.cantidad += 1;
    return true;
  }

  /// Resta una unidad; elimina el renglón cuando llega a cero.
  void restar(CuentaItem item) {
    item.cantidad -= 1;
    if (item.cantidad <= 0) {
      _items.remove(item);
    }
  }

  void quitar(CuentaItem item) => _items.remove(item);

  /// Registra una resta al total de la cuenta.
  void agregarDeduccion(Deduccion deduccion) => _deducciones.add(deduccion);

  /// Quita una resta aplicada (por identidad o por posición).
  void quitarDeduccion(Deduccion deduccion) => _deducciones.remove(deduccion);

  void limpiar() {
    _items.clear();
    _deducciones.clear();
  }

  /// Actualiza precio y existencias con la versión más reciente del producto.
  void sincronizar(Producto actualizado) {
    final item = itemDe(actualizado.id);
    if (item == null) {
      return;
    }
    item.producto = actualizado;
    if (item.cantidad > actualizado.cantidad) {
      item.cantidad = actualizado.cantidad;
    }
    if (item.cantidad <= 0) {
      _items.remove(item);
    }
  }
}
