/// Anaquel / sección personalizada del Modo Ferretería.
class Anaquel {
  const Anaquel({required this.id, required this.nombre});

  final String id;
  final String nombre;

  factory Anaquel.fromJson(Map<String, dynamic> json) {
    return Anaquel(
      id: (json['id'] ?? '').toString(),
      nombre: (json['nombre'] ?? json['name'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'nombre': nombre};
}
