/// Envase dejado o prestado con dinero a regresar (Importes).
class Deposito {
  const Deposito({
    required this.id,
    required this.nombre,
    this.envases = 1,
    this.prestado = false,
    this.dineroARegresar = 0,
    this.creadoEn,
  });

  final String id;
  final String nombre;
  final int envases;

  /// `true` si el envase se prestó (sin dinero a regresar).
  final bool prestado;
  final double dineroARegresar;
  final DateTime? creadoEn;

  factory Deposito.fromJson(Map<String, dynamic> json) {
    return Deposito(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      envases: (json['bottles_count'] as num?)?.toInt() ?? 1,
      prestado: json['is_borrowed'] as bool? ?? false,
      dineroARegresar: (json['refund_amount'] as num?)?.toDouble() ?? 0,
      creadoEn: DateTime.tryParse(
        (json['created_at'] ?? '').toString(),
      )?.toLocal(),
    );
  }
}

/// Pedido especial encargado por una persona.
class Encargo {
  const Encargo({
    required this.id,
    required this.nombre,
    required this.descripcion,
    this.creadoEn,
  });

  final String id;
  final String nombre;
  final String descripcion;
  final DateTime? creadoEn;

  factory Encargo.fromJson(Map<String, dynamic> json) {
    return Encargo(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      descripcion: (json['description'] ?? '').toString(),
      creadoEn: DateTime.tryParse(
        (json['created_at'] ?? '').toString(),
      )?.toLocal(),
    );
  }
}
