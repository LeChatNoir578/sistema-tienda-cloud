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
    );
  }
}
