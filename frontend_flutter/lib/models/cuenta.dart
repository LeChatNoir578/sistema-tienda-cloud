import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'producto.dart';

/// Un producto con la cantidad que se va a cobrar en la cuenta actual.
class CuentaItem {
  CuentaItem({
    required this.producto,
    this.cantidad = 1,
    this.isFreeItem = false,
    this.pesoKg,
    this.subtotalLibre,
  });

  Producto producto;
  int cantidad;

  /// `true` para productos libres / a granel (sin stock que descontar).
  final bool isFreeItem;

  /// Peso capturado en kg cuando el libre se cobra por peso.
  final double? pesoKg;

  /// Monto ya calculado para un renglón libre.
  final double? subtotalLibre;

  /// Unidades disponibles en el inventario según la última lectura.
  int get disponible => isFreeItem ? cantidad : producto.cantidad;

  /// Subtotal del renglón (los libres usan el monto capturado).
  double get subtotal => isFreeItem
      ? (subtotalLibre ?? producto.precioVenta * cantidad)
      : producto.precioVenta * cantidad;
}

/// Cuenta de cobro (carrito): renglones y restas listos para la factura.
class Cuenta {
  final List<CuentaItem> _items = <CuentaItem>[];
  final List<Deduccion> _deducciones = <Deduccion>[];

  /// Cómo se capturaron los renglones: search, scanner o mixed.
  final Set<String> _metodos = <String>{};

  /// Notifica cambios del carrito para redibujar sólo los widgets que lo
  /// muestran (contador, total) en lugar de toda la pantalla.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void _touch() => revision.value += 1;

  /// 'search' | 'scanner' | 'mixed' | null si la cuenta está vacía.
  String? get entryMethod {
    if (_metodos.isEmpty) return null;
    if (_metodos.length == 1) return _metodos.first;
    return 'mixed';
  }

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
      if (!item.isFreeItem && item.producto.id == productoId) {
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
  bool agregar(
    Producto producto, {
    int cantidad = 1,
    String metodo = 'scanner',
  }) {
    if (cantidad <= 0) {
      return false;
    }
    // Validación de existencias desactivada temporalmente: siempre se puede
    // vender, aunque el stock sea 0 o menor a la cantidad pedida.
    final item = itemDe(producto.id);
    final actual = item?.cantidad ?? 0;
    _metodos.add(metodo);
    _touch();
    if (item == null) {
      _items.add(CuentaItem(producto: producto, cantidad: cantidad));
    } else {
      item
        ..producto = producto
        ..cantidad = actual + cantidad;
    }
    return true;
  }

  /// Agrega un **producto libre / a granel**: sin código, sin stock.
  ///
  /// `monto` es el total a cobrar en este renglón (ya calculado por monto
  /// directo o por precio/kg × peso). Nunca se descuenta inventario.
  void agregarLibre({
    required String nombre,
    required double monto,
    double? pesoKg,
  }) {
    _metodos.add('search');
    _touch();
    final limpio = monto < 0 ? 0.0 : monto;
    final synthetic = Producto(
      id: 'libre-${_items.length}-${nombre.hashCode}',
      nombre: nombre,
      cantidad: 0,
      precioVenta: limpio,
      categoria: 'Producto libre',
    );
    _items.add(
      CuentaItem(
        producto: synthetic,
        cantidad: 1,
        isFreeItem: true,
        pesoKg: pesoKg,
        subtotalLibre: limpio,
      ),
    );
  }

  /// Suma una unidad a un renglón existente (sin límite de stock por ahora).
  bool sumar(CuentaItem item) {
    if (item.isFreeItem) {
      return false;
    }
    item.cantidad += 1;
    _touch();
    return true;
  }

  /// Fija la cantidad de un renglón; 0 lo elimina.
  ///
  /// La validación de existencias está desactivada temporalmente.
  void fijarCantidad(CuentaItem item, int cantidad) {
    if (item.isFreeItem) {
      return;
    }
    if (cantidad <= 0) {
      _items.remove(item);
      _touch();
      return;
    }
    item.cantidad = cantidad;
    _touch();
  }

  /// Resta una unidad; elimina el renglón cuando llega a cero o si es libre.
  void restar(CuentaItem item) {
    if (item.isFreeItem) {
      _items.remove(item);
      return;
    }
    item.cantidad -= 1;
    if (item.cantidad <= 0) {
      _items.remove(item);
    }
    _touch();
  }

  void quitar(CuentaItem item) {
    _items.remove(item);
    _touch();
  }

  /// Ordena los renglones: por nombre, por importe o deja el orden actual.
  void ordenar(String criterio) {
    switch (criterio) {
      case 'price':
        _items.sort((a, b) => b.subtotal.compareTo(a.subtotal));
      case 'name':
        _items.sort(
          (a, b) => a.producto.nombre.toLowerCase().compareTo(
            b.producto.nombre.toLowerCase(),
          ),
        );
      default:
        return;
    }
    _touch();
  }

  /// Registra una resta al total de la cuenta.
  void agregarDeduccion(Deduccion deduccion) {
    _deducciones.add(deduccion);
    _touch();
  }

  /// Quita una resta aplicada (por identidad o por posición).
  void quitarDeduccion(Deduccion deduccion) {
    _deducciones.remove(deduccion);
    _touch();
  }

  void limpiar() {
    _items.clear();
    _deducciones.clear();
    _metodos.clear();
    _touch();
  }

  /// Actualiza precio y existencias con la versión más reciente del producto.
  void sincronizar(Producto actualizado) {
    final item = itemDe(actualizado.id);
    if (item == null || item.isFreeItem) {
      return;
    }
    item.producto = actualizado;
    // No se recorta la cantidad del carrito por el stock: se puede vender
    // aunque la existencia sea menor (validación desactivada por ahora).
  }
}
