/// Sub-usuario (cajero) o dueño dentro de una tienda.
class Empleado {
  const Empleado({
    required this.id,
    required this.nombre,
    required this.usuario,
    this.rol = 'cashier',
    this.activo = true,
    this.storeId,
    this.businessMode,
    this.creadoEn,
  });

  final String id;
  final String nombre;
  final String usuario;

  /// 'owner' o 'cashier'.
  final String rol;
  final bool activo;
  final String? storeId;
  final String? businessMode;
  final DateTime? creadoEn;

  bool get esDueno => rol == 'owner';

  factory Empleado.fromJson(Map<String, dynamic> json) {
    return Empleado(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      usuario: (json['username'] ?? '').toString(),
      rol: (json['role'] ?? 'cashier').toString(),
      activo: json['active'] as bool? ?? true,
      storeId: (json['store_id'] ?? json['storeId'])?.toString(),
      businessMode: (json['business_mode'] ?? json['businessMode'])?.toString(),
      creadoEn: DateTime.tryParse((json['created_at'] ?? '').toString()),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': nombre,
    'username': usuario,
    'role': rol,
    'active': activo,
    if (storeId != null && storeId!.isNotEmpty) 'store_id': storeId,
    if (businessMode != null && businessMode!.isNotEmpty)
      'business_mode': businessMode,
    if (creadoEn != null) 'created_at': creadoEn!.toUtc().toIso8601String(),
  };
}
