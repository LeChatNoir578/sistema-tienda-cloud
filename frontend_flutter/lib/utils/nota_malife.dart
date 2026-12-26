import 'dart:convert';

import 'nota_proveedor_export.dart';

/// Contenido validado de una nota `.malife.json` de proveedor.
class NotaMalifeArchivo {
  const NotaMalifeArchivo({
    this.supplier,
    this.customer,
    this.fecha,
    required this.items,
  });

  final String? supplier;
  final String? customer;
  final DateTime? fecha;

  /// Renglones normalizados con el esquema nativo (`nombre`, `cantidad`,
  /// `precio_compra`, `precio_venta`, `codigo_barras`, `categoria`).
  final List<Map<String, dynamic>> items;
}

double _double(dynamic valor, double defecto) {
  if (valor is num) return valor.toDouble();
  if (valor == null) return defecto;
  final limpio = valor.toString().replaceAll(',', '.').replaceAll(r'$', '').trim();
  return double.tryParse(limpio) ?? defecto;
}

double? _doubleOpcional(dynamic valor) {
  if (valor == null || valor.toString().trim().isEmpty) return null;
  if (valor is num) return valor.toDouble();
  final limpio = valor.toString().replaceAll(',', '.').replaceAll(r'$', '').trim();
  return double.tryParse(limpio);
}

String _texto(dynamic valor) => (valor ?? '').toString().trim();

/// Valida el archivo y devuelve sus renglones listos para el importador.
///
/// Acepta el esquema nativo (`proveedor`, `fecha`, `productos` con `nombre`,
/// `cantidad`, `precio_compra`, `precio_venta`, `codigo_barras`, `categoria`)
/// y también el esquema anterior en inglés para no romper notas ya generadas.
///
/// Lanza [FormatException] con un mensaje mostrable al usuario si el archivo
/// no es una nota MaLife o no trae productos.
NotaMalifeArchivo leerNotaMalife(String contenido) {
  final Object? crudo;
  try {
    crudo = jsonDecode(contenido);
  } on FormatException {
    throw const FormatException('El archivo no contiene un JSON válido.');
  }
  if (crudo is! Map) {
    throw const FormatException('El archivo no es una nota MaLife válida.');
  }
  final datos = Map<String, dynamic>.from(crudo);
  final schema = _texto(datos['schema']);
  final esNativo =
      schema == notaProveedorSchema ||
      (schema.isEmpty && datos['productos'] is List);
  final esLegacy =
      schema == notaProveedorLegacySchema && datos['items'] is List;
  if (!esNativo && !esLegacy) {
    throw const FormatException('El archivo no es una nota MaLife válida.');
  }

  final crudos = esLegacy ? datos['items'] : datos['productos'];
  if (crudos is! List) {
    throw const FormatException('El archivo no es una nota MaLife válida.');
  }

  final items = <Map<String, dynamic>>[];
  for (final raw in crudos) {
    if (raw is! Map) continue;
    final fila = Map<String, dynamic>.from(raw);
    final nombre = _texto(fila['nombre'] ?? fila['name']);
    if (nombre.isEmpty) continue;
    final cantidad = _double(fila['cantidad'] ?? fila['quantity'], 1);
    final compra = _double(
      fila['precio_compra'] ?? fila['unit_cost'] ?? fila['costo'],
      0,
    );
    final venta = _doubleOpcional(
      fila['precio_venta'] ??
          fila['sale_price'] ??
          fila['suggested_price'],
    );
    final codigo = _texto(fila['codigo_barras'] ?? fila['barcode']);
    final categoria = _texto(fila['categoria'] ?? fila['category']);
    final subtotal = _doubleOpcional(fila['subtotal']);
    items.add(<String, dynamic>{
      'nombre': nombre,
      'cantidad': cantidad,
      'precio_compra': compra,
      'precio_venta': venta,
      'codigo_barras': codigo.isEmpty ? null : codigo,
      'categoria': categoria.isEmpty ? null : categoria,
      'subtotal': subtotal ?? (cantidad * compra),
    });
  }
  if (items.isEmpty) {
    throw const FormatException('La nota MaLife no trae productos.');
  }

  final proveedor = _texto(
    datos['proveedor'] ?? datos['supplier'] ?? datos['supplier_name'],
  );
  final cliente = _texto(datos['cliente'] ?? datos['customer']);
  final fecha = DateTime.tryParse(
    _texto(datos['fecha'] ?? datos['generated_at']),
  );
  return NotaMalifeArchivo(
    supplier: proveedor.isEmpty ? null : proveedor,
    customer: cliente.isEmpty ? null : cliente,
    fecha: fecha,
    items: items,
  );
}
