/// Platillo del menú (Modo Comida).
class MenuItem {
  const MenuItem({
    required this.id,
    required this.nombre,
    this.categoria = 'General',
    this.precio = 0,
    this.costo = 0,
    this.disponible = true,
    this.grupos = const <dynamic>[],
  });

  final String id;
  final String nombre;
  final String categoria;
  final double precio;
  final double costo;
  final bool disponible;

  /// Grupos de modificadores configurables por negocio.
  final List<dynamic> grupos;

  bool get tieneModificadores => grupos.isNotEmpty;

  factory MenuItem.fromJson(Map<String, dynamic> json) {
    return MenuItem(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      categoria: (json['category'] ?? 'General').toString(),
      precio: (json['price'] as num?)?.toDouble() ?? 0,
      costo: (json['cost'] as num?)?.toDouble() ?? 0,
      disponible: json['available'] as bool? ?? true,
      grupos: (json['modifier_groups'] as List?) ?? const <dynamic>[],
    );
  }
}

/// Platillo dentro de una cuenta abierta.
class PedidoItem {
  const PedidoItem({
    required this.nombre,
    this.cantidad = 1,
    this.precio = 0,
    this.modificadores = const <String>[],
    this.notas = '',
  });

  final String nombre;
  final int cantidad;
  final double precio;
  final List<String> modificadores;
  final String notas;

  double get subtotal => cantidad * precio;

  factory PedidoItem.fromJson(Map<String, dynamic> json) {
    return PedidoItem(
      nombre: (json['name'] ?? '').toString(),
      cantidad: (json['quantity'] as num?)?.toInt() ?? 1,
      precio: (json['price'] as num?)?.toDouble() ?? 0,
      modificadores: ((json['modifiers'] as List?) ?? const [])
          .map((m) => m.toString())
          .toList(),
      notas: (json['notes'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'name': nombre,
    'quantity': cantidad,
    'price': precio,
    'modifiers': modificadores,
    'notes': notas,
  };
}

/// Cuenta abierta: mesa, para llevar o domicilio.
class PedidoAbierto {
  const PedidoAbierto({
    required this.id,
    required this.tipo,
    required this.etiqueta,
    this.cliente,
    this.telefono,
    this.direccion,
    this.horaRecoger,
    this.items = const <PedidoItem>[],
    this.estadoCocina = 'pending',
    this.subtotal = 0,
    this.total = 0,
    this.creadoPor,
    this.creadoEn,
  });

  final String id;
  final String tipo; // table | takeout | delivery
  final String etiqueta;
  final String? cliente;
  final String? telefono;
  final String? direccion;
  final String? horaRecoger;
  final List<PedidoItem> items;
  final String estadoCocina;
  final double subtotal;
  final double total;
  final String? creadoPor;
  final DateTime? creadoEn;

  String get tipoLabel => switch (tipo) {
    'takeout' => 'Para llevar',
    'delivery' => 'Domicilio',
    _ => 'Mesa',
  };

  factory PedidoAbierto.fromJson(Map<String, dynamic> json) {
    return PedidoAbierto(
      id: (json['id'] ?? '').toString(),
      tipo: (json['order_type'] ?? 'table').toString(),
      etiqueta: (json['label'] ?? '').toString(),
      cliente: json['customer_name']?.toString(),
      telefono: json['customer_phone']?.toString(),
      direccion: json['address']?.toString(),
      horaRecoger: json['pickup_time']?.toString(),
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => PedidoItem.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      estadoCocina: (json['kitchen_status'] ?? 'pending').toString(),
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0,
      total: (json['total'] as num?)?.toDouble() ?? 0,
      creadoPor: json['created_by']?.toString(),
      creadoEn: DateTime.tryParse((json['created_at'] ?? '').toString()),
    );
  }
}
