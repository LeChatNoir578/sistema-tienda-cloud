/// Turno de caja (apertura, corte en vivo y cierre).
class Turno {
  const Turno({
    required this.id,
    this.estado = 'open',
    this.abiertoPor = '',
    this.cerradoPor,
    this.fondoInicial = 0,
    this.esperado = 0,
    this.contado,
    this.diferencia,
    this.ventas = 0,
    this.cuentas = 0,
    this.misVentas = 0,
    this.misCuentas = 0,
    this.abiertoEn,
    this.cerradoEn,
  });

  final String id;
  final String estado;
  final String abiertoPor;
  final String? cerradoPor;
  final double fondoInicial;
  final double esperado;
  final double? contado;
  final double? diferencia;
  final double ventas;
  final int cuentas;

  /// Ventas y cuentas del usuario que consulta (para el cajero).
  final double misVentas;
  final int misCuentas;
  final DateTime? abiertoEn;
  final DateTime? cerradoEn;

  bool get abierto => estado == 'open';

  factory Turno.fromJson(Map<String, dynamic> json) {
    DateTime? fecha(String clave) =>
        DateTime.tryParse((json[clave] ?? '').toString())?.toLocal();
    double num_(String clave) => (json[clave] as num?)?.toDouble() ?? 0;
    return Turno(
      id: (json['id'] ?? '').toString(),
      estado: (json['status'] ?? 'open').toString(),
      abiertoPor: (json['opened_by'] ?? '').toString(),
      cerradoPor: json['closed_by']?.toString(),
      fondoInicial: num_('opening_cash'),
      esperado: num_('expected_cash'),
      contado: json['actual_cash'] == null
          ? null
          : (json['actual_cash'] as num).toDouble(),
      diferencia: json['difference'] == null
          ? null
          : (json['difference'] as num).toDouble(),
      ventas: num_('ventas'),
      cuentas: (json['cuentas'] as num?)?.toInt() ?? 0,
      misVentas: num_('my_sales'),
      misCuentas: (json['my_orders'] as num?)?.toInt() ?? 0,
      abiertoEn: fecha('opened_at'),
      cerradoEn: fecha('closed_at'),
    );
  }
}

/// Corte del Modo Comida: por empleado, tipo de servicio y top 5.
class CorteComida {
  const CorteComida({
    this.rango = 'day',
    this.desde,
    this.hasta,
    this.totalVentas = 0,
    this.cuentas = 0,
    this.empleados = const <CorteEmpleado>[],
    this.mesas = 0,
    this.paraLlevar = 0,
    this.domicilio = 0,
    this.top = const <CorteTop>[],
  });

  final String rango;
  final String? desde;
  final String? hasta;
  final double totalVentas;
  final int cuentas;
  final List<CorteEmpleado> empleados;
  final double mesas;
  final double paraLlevar;
  final double domicilio;
  final List<CorteTop> top;

  factory CorteComida.fromJson(Map<String, dynamic> json) {
    final tipos = json['by_order_type'] is Map
        ? Map<String, dynamic>.from(json['by_order_type'] as Map)
        : const <String, dynamic>{};
    double num_(dynamic v) => (v as num?)?.toDouble() ?? 0;
    return CorteComida(
      rango: (json['range'] ?? 'day').toString(),
      desde: json['desde']?.toString(),
      hasta: json['hasta']?.toString(),
      totalVentas: num_(json['total_sales']),
      cuentas: (json['orders_count'] as num?)?.toInt() ?? 0,
      empleados: ((json['by_employee'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => CorteEmpleado.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      mesas: num_(tipos['table']),
      paraLlevar: num_(tipos['takeout']),
      domicilio: num_(tipos['delivery']),
      top: ((json['top_items'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => CorteTop.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }
}

class CorteEmpleado {
  const CorteEmpleado({required this.nombre, this.cuentas = 0, this.total = 0});

  final String nombre;
  final int cuentas;
  final double total;

  factory CorteEmpleado.fromJson(Map<String, dynamic> json) => CorteEmpleado(
    nombre: (json['name'] ?? '').toString(),
    cuentas: (json['orders'] as num?)?.toInt() ?? 0,
    total: (json['total'] as num?)?.toDouble() ?? 0,
  );
}

class CorteTop {
  const CorteTop({required this.nombre, this.cantidad = 0});

  final String nombre;
  final int cantidad;

  factory CorteTop.fromJson(Map<String, dynamic> json) => CorteTop(
    nombre: (json['name'] ?? '').toString(),
    cantidad: (json['quantity'] as num?)?.toInt() ?? 0,
  );
}
