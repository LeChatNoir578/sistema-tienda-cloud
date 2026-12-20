/// Renglón de lo que se llevó un deudor.
class DeudorItem {
  const DeudorItem({required this.nombre, this.cantidad = 1, this.precio = 0});

  final String nombre;
  final int cantidad;
  final double precio;

  double get subtotal => cantidad * precio;

  factory DeudorItem.fromJson(Map<String, dynamic> json) {
    return DeudorItem(
      nombre: (json['name'] ?? '').toString(),
      cantidad: (json['quantity'] as num?)?.toInt() ?? 1,
      precio: (json['price'] as num?)?.toDouble() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': nombre,
    'quantity': cantidad,
    'price': precio,
  };
}

/// Abono registrado en la cuenta de un deudor.
class PagoDeudor {
  const PagoDeudor({required this.monto, this.fecha, this.creadoPor});

  final double monto;
  final DateTime? fecha;

  /// Quién registró el abono ("Ana", "Dueño").
  final String? creadoPor;

  factory PagoDeudor.fromJson(Map<String, dynamic> json) {
    return PagoDeudor(
      monto: (json['amount'] as num?)?.toDouble() ?? 0,
      fecha: DateTime.tryParse((json['date'] ?? '').toString())?.toLocal(),
      creadoPor: json['created_by']?.toString(),
    );
  }
}

/// Cuenta de fiado de una persona.
class Deudor {
  const Deudor({
    required this.id,
    required this.nombre,
    this.motivo,
    this.telefono,
    this.items = const <DeudorItem>[],
    this.totalDeuda = 0,
    this.pagos = const <PagoDeudor>[],
    this.creadoPor,
    this.ultimoMovimientoPor,
    this.creadoEn,
    this.actualizadoEn,
  });

  final String id;
  final String nombre;
  final String? motivo;

  /// Teléfono de la persona (para el recordatorio de WhatsApp).
  final String? telefono;
  final List<DeudorItem> items;
  final double totalDeuda;
  final List<PagoDeudor> pagos;

  /// Quién abrió la cuenta y quién hizo el último movimiento.
  final String? creadoPor;
  final String? ultimoMovimientoPor;
  final DateTime? creadoEn;
  final DateTime? actualizadoEn;

  /// Texto breve con lo que se llevó (para la tarjeta).
  String get itemsTexto =>
      items.map((item) => '${item.cantidad}× ${item.nombre}').join(' · ');

  /// Copia con el saldo actualizado (para reflejar abonos sin recargar).
  Deudor copyWith({double? totalDeuda, List<PagoDeudor>? pagos}) {
    return Deudor(
      id: id,
      nombre: nombre,
      motivo: motivo,
      telefono: telefono,
      items: items,
      totalDeuda: totalDeuda ?? this.totalDeuda,
      pagos: pagos ?? this.pagos,
      creadoPor: creadoPor,
      ultimoMovimientoPor: ultimoMovimientoPor,
      creadoEn: creadoEn,
      actualizadoEn: actualizadoEn,
    );
  }

  factory Deudor.fromJson(Map<String, dynamic> json) {
    return Deudor(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      motivo: json['reason'] as String?,
      telefono: json['telefono'] as String?,
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => DeudorItem.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      totalDeuda: (json['total_debt'] as num?)?.toDouble() ?? 0,
      pagos: ((json['payments'] as List?) ?? const [])
          .whereType<Map>()
          .map((pago) => PagoDeudor.fromJson(Map<String, dynamic>.from(pago)))
          .toList(),
      creadoPor: json['created_by']?.toString(),
      ultimoMovimientoPor: json['ultimo_movimiento_por']?.toString(),
      creadoEn: DateTime.tryParse((json['created_at'] ?? '').toString()),
      actualizadoEn: DateTime.tryParse((json['updated_at'] ?? '').toString()),
    );
  }
}

/// Lista activa + gran total fiado por cobrar.
class DeudoresResumen {
  const DeudoresResumen({this.deudores = const <Deudor>[], this.granTotal = 0});

  final List<Deudor> deudores;
  final double granTotal;

  factory DeudoresResumen.fromJson(Map<String, dynamic> json) {
    return DeudoresResumen(
      deudores: ((json['debtors'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => Deudor.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      granTotal: (json['grand_total'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Resultado de un abono: parcial o cuenta liquidada.
class PagoResultado {
  const PagoResultado({
    required this.status,
    required this.abonado,
    required this.restante,
  });

  final String status; // partial | paid_off
  final double abonado;
  final double restante;

  bool get liquidado => status == 'paid_off';

  factory PagoResultado.fromJson(Map<String, dynamic> json) {
    return PagoResultado(
      status: (json['status'] ?? 'partial').toString(),
      abonado: (json['abonado'] as num?)?.toDouble() ?? 0,
      restante: (json['remaining'] as num?)?.toDouble() ?? 0,
    );
  }
}
