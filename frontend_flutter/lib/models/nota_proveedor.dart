/// Renglón detectado en una nota de proveedor.
class NotaProveedorItem {
  const NotaProveedorItem({
    required this.nombre,
    this.cantidad = 1,
    this.costo = 0,
    this.sugerido,
    this.precioVenta = 0,
    this.codigoBarras,
    this.categoria,
    this.productoId,
    this.productoNombre,
    this.accion = 'create',
  });

  final String nombre;
  final double cantidad;
  final double costo;
  final double? sugerido;
  final double precioVenta;
  final String? codigoBarras;
  final String? categoria;
  final String? productoId;
  final String? productoNombre;
  final String accion; // create | update

  bool get actualiza => accion == 'update';

  NotaProveedorItem copyWith({
    String? nombre,
    double? cantidad,
    double? costo,
    double? precioVenta,
    String? codigoBarras,
    String? categoria,
  }) {
    return NotaProveedorItem(
      nombre: nombre ?? this.nombre,
      cantidad: cantidad ?? this.cantidad,
      costo: costo ?? this.costo,
      sugerido: sugerido,
      precioVenta: precioVenta ?? this.precioVenta,
      codigoBarras: codigoBarras ?? this.codigoBarras,
      categoria: categoria ?? this.categoria,
      productoId: productoId,
      productoNombre: productoNombre,
      accion: accion,
    );
  }

  factory NotaProveedorItem.fromJson(Map<String, dynamic> json) {
    final codigo = (json['barcode'] ?? json['codigo_barras'] ?? '')
        .toString()
        .trim();
    final categoria = (json['category'] ?? json['categoria'] ?? '')
        .toString()
        .trim();
    return NotaProveedorItem(
      nombre: (json['name'] ?? json['nombre'] ?? '').toString(),
      cantidad:
          (json['quantity'] as num?)?.toDouble() ??
          (json['cantidad'] as num?)?.toDouble() ??
          1,
      costo:
          (json['unit_cost'] as num?)?.toDouble() ??
          (json['precio_compra'] as num?)?.toDouble() ??
          0,
      sugerido:
          (json['suggested_price'] as num?)?.toDouble() ??
          (json['precio_venta'] as num?)?.toDouble(),
      precioVenta:
          (json['sale_price'] as num?)?.toDouble() ??
          (json['precio_venta'] as num?)?.toDouble() ??
          0,
      codigoBarras: codigo.isEmpty ? null : codigo,
      categoria: categoria.isEmpty ? null : categoria,
      productoId: json['matched_product_id']?.toString(),
      productoNombre: json['matched_product_name']?.toString(),
      accion: (json['action'] ?? 'create').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': nombre,
    'quantity': cantidad,
    'unit_cost': costo,
    'sale_price': precioVenta,
    'matched_product_id': productoId,
    if (codigoBarras != null && codigoBarras!.trim().isNotEmpty)
      'barcode': codigoBarras!.trim(),
    if (categoria != null && categoria!.trim().isNotEmpty)
      'category': categoria!.trim(),
  };
}

/// Respuesta del escáner: ítems, margen usado y redondeo de la tienda.
class NotaProveedorParse {
  const NotaProveedorParse({
    this.proveedor,
    this.multiplicador = 1.22,
    this.redondear = false,
    this.items = const <NotaProveedorItem>[],
  });

  final String? proveedor;
  final double multiplicador;
  final bool redondear;
  final List<NotaProveedorItem> items;

  factory NotaProveedorParse.fromJson(Map<String, dynamic> json) {
    return NotaProveedorParse(
      proveedor: json['supplier']?.toString(),
      multiplicador: (json['multiplier'] as num?)?.toDouble() ?? 1.22,
      redondear: json['round_sale_price'] as bool? ?? false,
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => NotaProveedorItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

/// Renglón del creador de notas del proveedor.
class NotaCreadorItem {
  const NotaCreadorItem({
    required this.name,
    this.quantity = 1,
    this.unitCost = 0,
    this.suggestedPrice,
    this.subtotal = 0,
    this.codigoBarras,
    this.categoria,
  });

  final String name;
  final double quantity;
  final double unitCost;
  final double? suggestedPrice;
  final double subtotal;
  final String? codigoBarras;
  final String? categoria;

  factory NotaCreadorItem.fromJson(Map<String, dynamic> json) {
    return NotaCreadorItem(
      name: (json['name'] ?? json['nombre'] ?? '').toString(),
      quantity:
          (json['quantity'] as num?)?.toDouble() ??
          (json['cantidad'] as num?)?.toDouble() ??
          1,
      unitCost:
          (json['unit_cost'] as num?)?.toDouble() ??
          (json['precio_compra'] as num?)?.toDouble() ??
          0,
      suggestedPrice:
          (json['suggested_price'] as num?)?.toDouble() ??
          (json['precio_venta'] as num?)?.toDouble(),
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0,
      codigoBarras:
          (json['codigo_barras'] ?? json['barcode'])?.toString().trim(),
      categoria:
          (json['categoria'] ?? json['category'])?.toString().trim(),
    );
  }
}

/// Respuesta del creador de notas (subtotales y total ya calculados).
class NotaCreador {
  const NotaCreador({
    this.supplierName,
    this.items = const <NotaCreadorItem>[],
    this.total = 0,
  });

  final String? supplierName;
  final List<NotaCreadorItem> items;
  final double total;

  factory NotaCreador.fromJson(Map<String, dynamic> json) {
    return NotaCreador(
      supplierName: json['supplier_name']?.toString(),
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => NotaCreadorItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      total: (json['total'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Resultado de aplicar la nota al inventario.
class NotaAplicada {
  const NotaAplicada({
    this.guardados = 0,
    this.creados = 0,
    this.actualizados = 0,
    this.facturaId,
    this.mensaje = '',
  });

  final int guardados;
  final int creados;
  final int actualizados;
  final String? facturaId;
  final String mensaje;

  factory NotaAplicada.fromJson(Map<String, dynamic> json) {
    return NotaAplicada(
      guardados: (json['saved_count'] as num?)?.toInt() ?? 0,
      creados: (json['created_count'] as num?)?.toInt() ?? 0,
      actualizados: (json['updated_count'] as num?)?.toInt() ?? 0,
      facturaId: json['invoice_id']?.toString(),
      mensaje: (json['message'] ?? 'Listo.').toString(),
    );
  }
}
