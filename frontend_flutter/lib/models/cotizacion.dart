/// Renglón de una cotización de ferretería.
class CotizacionItem {
  const CotizacionItem({
    this.itemId,
    required this.nombre,
    this.medida,
    this.cantidad = 1,
    this.unidad = 'pza',
    this.precioUnitario = 0,
    this.subtotal,
  });

  final String? itemId;
  final String nombre;
  final String? medida;
  final double cantidad;
  final String unidad;
  final double precioUnitario;
  final double? subtotal;

  double get importe => subtotal ?? cantidad * precioUnitario;

  factory CotizacionItem.fromJson(Map<String, dynamic> json) {
    return CotizacionItem(
      itemId: json['item_id']?.toString(),
      nombre: (json['name'] ?? '').toString(),
      medida: json['size_spec']?.toString(),
      cantidad: (json['qty'] as num?)?.toDouble() ?? 1,
      unidad: (json['unit_type'] ?? 'pza').toString(),
      precioUnitario: (json['unit_price'] as num?)?.toDouble() ?? 0,
      subtotal: (json['subtotal'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
    'item_id': itemId,
    'name': nombre,
    'size_spec': medida,
    'qty': cantidad,
    'unit_type': unidad,
    'unit_price': precioUnitario,
  };
}

/// Cotización / presupuesto de ferretería.
class Cotizacion {
  const Cotizacion({
    required this.id,
    this.cliente,
    this.telefono,
    this.proyecto,
    this.items = const <CotizacionItem>[],
    this.total = 0,
    this.estado = 'pending',
    this.creadaEn,
    this.expiraEn,
  });

  final String id;
  final String? cliente;
  final String? telefono;
  final String? proyecto;
  final List<CotizacionItem> items;
  final double total;
  final String estado; // pending | approved | cancelled
  final DateTime? creadaEn;
  final DateTime? expiraEn;

  String get estadoLabel => switch (estado) {
    'approved' => 'Aprobada / Vendida',
    'cancelled' => 'Cancelada',
    _ => 'Pendiente',
  };

  factory Cotizacion.fromJson(Map<String, dynamic> json) {
    return Cotizacion(
      id: (json['id'] ?? '').toString(),
      cliente: json['customer_name']?.toString(),
      telefono: json['customer_phone']?.toString(),
      proyecto: json['project_name']?.toString(),
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((i) => CotizacionItem.fromJson(Map<String, dynamic>.from(i)))
          .toList(),
      total: (json['total'] as num?)?.toDouble() ?? 0,
      estado: (json['status'] ?? 'pending').toString(),
      creadaEn: DateTime.tryParse(
        (json['created_at'] ?? '').toString(),
      )?.toLocal(),
      expiraEn: DateTime.tryParse(
        (json['expires_at'] ?? '').toString(),
      )?.toLocal(),
    );
  }
}
