/// Producto del inventario.
class Producto {
  const Producto({
    required this.id,
    required this.nombre,
    required this.cantidad,
    required this.precioVenta,
    required this.categoria,
    this.codigoBarras,
    this.especificaciones,
    this.actualizadoEn,
  });

  final String id;
  final String nombre;
  final String? codigoBarras;
  final int cantidad;
  final double precioVenta;
  final String categoria;
  final dynamic especificaciones;
  final DateTime? actualizadoEn;

  factory Producto.fromJson(Map<String, dynamic> json) {
    return Producto(
      id: (json['id'] ?? '').toString(),
      nombre: (json['nombre'] ?? 'Sin nombre').toString(),
      codigoBarras: json['codigo_barras'] as String?,
      cantidad: (json['cantidad'] as num?)?.toInt() ?? 0,
      precioVenta: (json['precio_venta'] as num?)?.toDouble() ?? 0,
      categoria: (json['categoria'] ?? 'General').toString(),
      especificaciones: json['especificaciones'],
      actualizadoEn: DateTime.tryParse(
        (json['actualizado_en'] ?? '').toString(),
      )?.toLocal(),
    );
  }

  Producto copyWith({int? cantidad}) {
    return Producto(
      id: id,
      nombre: nombre,
      codigoBarras: codigoBarras,
      cantidad: cantidad ?? this.cantidad,
      precioVenta: precioVenta,
      categoria: categoria,
      especificaciones: especificaciones,
      actualizadoEn: actualizadoEn,
    );
  }

  /// Texto legible para especificaciones que pueden ser string o mapa.
  String get especificacionesTexto {
    final value = especificaciones;
    if (value == null) {
      return '';
    }
    if (value is Map) {
      return value.entries
          .where((entry) => entry.value != null)
          .map((entry) => '${entry.key}: ${entry.value}')
          .join(' · ');
    }
    return value.toString();
  }

  bool get sinStock => cantidad <= 0;
  bool get stockBajo => cantidad > 0 && cantidad <= 5;
}

/// Datos para crear un producto.
class ProductoInput {
  const ProductoInput({
    required this.nombre,
    required this.cantidad,
    required this.precioVenta,
    required this.categoria,
    this.codigoBarras,
    this.especificaciones,
  });

  final String nombre;
  final String? codigoBarras;
  final int cantidad;
  final double precioVenta;
  final String categoria;
  final dynamic especificaciones;

  Map<String, dynamic> toJson() {
    return {
      'nombre': nombre,
      'codigo_barras': codigoBarras,
      'cantidad': cantidad,
      'precio_venta': precioVenta,
      'categoria': categoria,
      'especificaciones': especificaciones,
    };
  }
}

/// Artículo dentro de una factura.
class FacturaItem {
  const FacturaItem({
    required this.nombre,
    required this.cantidad,
    required this.precioUnitario,
    this.productoId,
  });

  final String? productoId;
  final String nombre;
  final int cantidad;
  final double precioUnitario;

  factory FacturaItem.fromJson(Map<String, dynamic> json) {
    return FacturaItem(
      productoId: json['producto_id'] as String?,
      nombre: (json['nombre'] ?? '').toString(),
      cantidad: (json['cantidad'] as num?)?.toInt() ?? 0,
      precioUnitario: (json['precio_unitario'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'producto_id': productoId,
      'nombre': nombre,
      'cantidad': cantidad,
      'precio_unitario': precioUnitario,
    };
  }
}

/// Factura (fase 2) devuelta por la API.
class Factura {
  const Factura({
    required this.id,
    required this.folio,
    required this.items,
    required this.total,
    this.montoRecibido = 0,
    this.cambio = 0,
    this.fecha,
    this.diaStr,
    this.usuarioId,
  });

  final String id;
  final String folio;
  final List<FacturaItem> items;
  final double total;
  final double montoRecibido;
  final double cambio;
  final DateTime? fecha;
  final String? diaStr;
  final String? usuarioId;

  factory Factura.fromJson(Map<String, dynamic> json) {
    final total = (json['total'] as num?)?.toDouble() ?? 0;
    return Factura(
      id: (json['id'] ?? '').toString(),
      folio: (json['folio'] ?? '').toString(),
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => FacturaItem.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      total: total,
      montoRecibido:
          (json['monto_recibido'] as num?)?.toDouble() ?? total,
      cambio: (json['cambio'] as num?)?.toDouble() ?? 0,
      fecha: DateTime.tryParse((json['fecha'] ?? '').toString())?.toLocal(),
      diaStr: json['dia_str'] as String?,
      usuarioId: json['usuario_id'] as String?,
    );
  }
}
