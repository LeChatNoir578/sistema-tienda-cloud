/// Proveedor de la agenda de llegadas.
class Proveedor {
  const Proveedor({
    required this.id,
    required this.nombre,
    required this.proximaVisita,
    this.telefono,
    this.notaProductos,
    this.recurrencia = 'once',
    this.ultimoEstado = 'pending',
    this.faltas = 0,
    this.ultimaNota,
    this.ultimaVisita,
    this.montoPorPagar = 0.0,
    this.fechaProximoPago,
    this.notaDeuda,
  });

  final String id;
  final String nombre;
  final String? telefono;
  final String? notaProductos;
  final DateTime proximaVisita;
  final String recurrencia; // once | weekly | biweekly | monthly
  final String ultimoEstado; // pending | arrived | missed
  final int faltas;
  final String? ultimaNota;
  final DateTime? ultimaVisita;

  /// Cuentas por pagar: monto pendiente, fecha de pago y nota de la deuda.
  final double montoPorPagar;
  final DateTime? fechaProximoPago;
  final String? notaDeuda;

  bool get recurrente =>
      recurrencia == 'weekly' ||
      recurrencia == 'biweekly' ||
      recurrencia == 'monthly';

  String get etiquetaRecurrencia => switch (recurrencia) {
    'weekly' => 'Semanal',
    'biweekly' => 'Quincenal',
    'monthly' => 'Mensual',
    _ => 'Una vez',
  };

  factory Proveedor.fromJson(Map<String, dynamic> json) {
    DateTime? fecha(String clave) =>
        DateTime.tryParse((json[clave] ?? '').toString())?.toLocal();
    return Proveedor(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? 'Proveedor').toString(),
      telefono: (json['phone'] ?? '').toString().trim().isEmpty
          ? null
          : json['phone'].toString(),
      notaProductos: (json['products_note'] ?? '').toString().trim().isEmpty
          ? null
          : json['products_note'].toString(),
      proximaVisita: fecha('next_visit_date') ?? DateTime.now(),
      recurrencia: (json['recurrence'] ?? 'once').toString(),
      ultimoEstado: (json['last_status'] ?? 'pending').toString(),
      faltas: (json['missed_count'] as num?)?.toInt() ?? 0,
      ultimaNota: (json['last_visit_note'] ?? '').toString().trim().isEmpty
          ? null
          : json['last_visit_note'].toString(),
      ultimaVisita: fecha('last_visit_at'),
      montoPorPagar: (json['monto_por_pagar'] as num?)?.toDouble() ?? 0.0,
      fechaProximoPago: fecha('fecha_proximo_pago'),
      notaDeuda: (json['nota_deuda'] ?? '').toString().trim().isEmpty
          ? null
          : json['nota_deuda'].toString(),
    );
  }

  /// Campos editables del saldo/deuda (se envían a `PATCH /suppliers/{id}`).
  Map<String, dynamic> get camposDeuda => <String, dynamic>{
    'monto_por_pagar': montoPorPagar,
    if (fechaProximoPago != null)
      'fecha_proximo_pago': fechaProximoPago!.toIso8601String(),
    if (notaDeuda != null && notaDeuda!.isNotEmpty) 'nota_deuda': notaDeuda,
  };

  /// Serializa el proveedor para guardar copias offline.
  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': nombre,
    'phone': telefono,
    'products_note': notaProductos,
    'next_visit_date': proximaVisita.toIso8601String(),
    'recurrence': recurrencia,
    'last_status': ultimoEstado,
    'missed_count': faltas,
    'last_visit_note': ultimaNota,
    'last_visit_at': ultimaVisita?.toIso8601String(),
    'monto_por_pagar': montoPorPagar,
    'fecha_proximo_pago': fechaProximoPago?.toIso8601String(),
    'nota_deuda': notaDeuda,
  };
}
