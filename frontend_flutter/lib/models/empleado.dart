/// Sub-usuario (cajero) o dueño dentro de una tienda.
class Empleado {
  const Empleado({
    required this.id,
    required this.nombre,
    required this.usuario,
    this.rol = 'cashier',
    this.activo = true,
    this.creadoEn,
  });

  final String id;
  final String nombre;
  final String usuario;

  /// 'owner' o 'cashier'.
  final String rol;
  final bool activo;
  final DateTime? creadoEn;

  bool get esDueno => rol == 'owner';

  factory Empleado.fromJson(Map<String, dynamic> json) {
    return Empleado(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      usuario: (json['username'] ?? '').toString(),
      rol: (json['role'] ?? 'cashier').toString(),
      activo: json['active'] as bool? ?? true,
      creadoEn: DateTime.tryParse((json['created_at'] ?? '').toString()),
    );
  }
}
