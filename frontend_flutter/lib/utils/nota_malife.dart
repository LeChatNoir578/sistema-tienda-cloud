import 'dart:convert';

import 'nota_proveedor_export.dart';

/// Contenido validado de un archivo `.malife.json` de nota de proveedor.
class NotaMalifeArchivo {
  const NotaMalifeArchivo({this.supplier, this.customer, required this.items});

  final String? supplier;
  final String? customer;
  final List<Map<String, dynamic>> items;
}

/// Valida el archivo y devuelve sus renglones listos para el importador.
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
  if (datos['schema'] != notaProveedorSchema || datos['items'] is! List) {
    throw const FormatException('El archivo no es una nota MaLife válida.');
  }
  final items = (datos['items'] as List)
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .where((e) => (e['name'] ?? '').toString().trim().isNotEmpty)
      .toList();
  if (items.isEmpty) {
    throw const FormatException('La nota MaLife no trae productos.');
  }
  final supplier = (datos['supplier'] ?? '').toString().trim();
  final customer = (datos['customer'] ?? '').toString().trim();
  return NotaMalifeArchivo(
    supplier: supplier.isEmpty ? null : supplier,
    customer: customer.isEmpty ? null : customer,
    items: items,
  );
}
