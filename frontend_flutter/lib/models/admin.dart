/// Tienda vista desde el Panel de Super Administrador.
class AdminStore {
  const AdminStore({
    required this.id,
    required this.nombre,
    this.status = 'active',
    this.plan = 'pilot',
    this.paymentStatus = 'pending',
    this.paidUntil,
    this.lastSaleAt,
    this.lastSyncAt,
    this.productos = 0,
    this.ventas = 0,
    this.usuarios = 0,
    this.businessMode = 'retail',
    this.ownerUsername,
    this.ownerName,
  });

  final String id;
  final String nombre;
  final String status;
  final String plan;
  final String paymentStatus;
  final DateTime? paidUntil;
  final DateTime? lastSaleAt;
  final DateTime? lastSyncAt;
  final int productos;
  final int ventas;
  final int usuarios;
  final String businessMode;
  final String? ownerUsername;
  final String? ownerName;

  bool get activa => status == 'active';
  bool get suspendida => status == 'suspended';
  bool get soloLectura => status == 'read_only';

  factory AdminStore.fromJson(Map<String, dynamic> json) {
    DateTime? fecha(String clave) =>
        DateTime.tryParse((json[clave] ?? '').toString())?.toLocal();
    return AdminStore(
      id: (json['id'] ?? '').toString(),
      nombre: (json['nombre'] ?? 'Tienda').toString(),
      status: (json['status'] ?? 'active').toString(),
      plan: (json['plan'] ?? 'pilot').toString(),
      paymentStatus: (json['payment_status'] ?? 'pending').toString(),
      paidUntil: fecha('paid_until'),
      lastSaleAt: fecha('last_sale_at'),
      lastSyncAt: fecha('last_sync_at'),
      productos: (json['productos'] as num?)?.toInt() ?? 0,
      ventas: (json['ventas'] as num?)?.toInt() ?? 0,
      usuarios: (json['usuarios'] as num?)?.toInt() ?? 0,
      businessMode: (json['business_mode'] ?? 'retail').toString(),
      ownerUsername: json['owner_username']?.toString(),
      ownerName: json['owner_name']?.toString(),
    );
  }
}

/// Registro de actividad del panel.
class AuditLog {
  const AuditLog({
    required this.id,
    required this.action,
    this.storeId,
    this.storeName,
    this.actorName,
    this.actorRole,
    this.details,
    this.createdAt,
  });

  final String id;
  final String action;
  final String? storeId;
  final String? storeName;
  final String? actorName;
  final String? actorRole;
  final Map<String, dynamic>? details;
  final DateTime? createdAt;

  /// Resumen legible del detalle (precio anterior → nuevo, etc.).
  String get detalleTexto {
    final d = details;
    if (d == null || d.isEmpty) return '';
    return d.entries
        .where((e) => e.value != null)
        .map((e) => '${e.key}: ${e.value}')
        .join(' · ');
  }

  factory AuditLog.fromJson(Map<String, dynamic> json) {
    return AuditLog(
      id: (json['id'] ?? '').toString(),
      action: (json['action'] ?? '').toString(),
      storeId: json['store_id']?.toString(),
      storeName: json['store_name']?.toString(),
      actorName: json['actor_name']?.toString(),
      actorRole: json['actor_role']?.toString(),
      details: json['details'] is Map
          ? Map<String, dynamic>.from(json['details'] as Map)
          : null,
      createdAt: DateTime.tryParse(
        (json['created_at'] ?? '').toString(),
      )?.toLocal(),
    );
  }
}

/// Error reciente registrado por la API.
class ApiErrorLog {
  const ApiErrorLog({
    required this.id,
    required this.mensaje,
    this.ruta,
    this.metodo,
    this.detalle,
    this.createdAt,
  });

  final String id;
  final String mensaje;
  final String? ruta;
  final String? metodo;
  final String? detalle;
  final DateTime? createdAt;

  factory ApiErrorLog.fromJson(Map<String, dynamic> json) {
    return ApiErrorLog(
      id: (json['id'] ?? '').toString(),
      mensaje: (json['mensaje'] ?? '').toString(),
      ruta: json['ruta']?.toString(),
      metodo: json['metodo']?.toString(),
      detalle: json['detalle']?.toString(),
      createdAt: DateTime.tryParse(
        (json['created_at'] ?? '').toString(),
      )?.toLocal(),
    );
  }
}
