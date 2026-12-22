/// Anaquel / sección personalizada del Modo Ferretería.
class Anaquel {
  const Anaquel({
    required this.id,
    required this.nombre,
    this.codigo,
    this.descripcion,
    this.orden = 0,
    this.productos = 0,
  });

  final String id;
  final String nombre;
  final String? codigo;
  final String? descripcion;
  final int orden;

  /// Productos asignados (lo calcula el servidor al listar).
  final int productos;

  /// Nombre con su código corto, para chips, badges y selectores.
  String get etiqueta {
    final codigoLimpio = (codigo ?? '').trim();
    return codigoLimpio.isEmpty ? nombre : '$nombre · $codigoLimpio';
  }

  factory Anaquel.fromJson(Map<String, dynamic> json) {
    String? texto(dynamic valor) {
      final limpio = (valor ?? '').toString().trim();
      return limpio.isEmpty ? null : limpio;
    }

    return Anaquel(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? json['nombre'] ?? '').toString().trim(),
      codigo: texto(json['code'] ?? json['codigo']),
      descripcion: texto(json['description'] ?? json['descripcion']),
      orden: (json['sort_order'] as num?)?.toInt() ?? 0,
      productos: (json['product_count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': nombre,
    'code': codigo,
    'description': descripcion,
    'sort_order': orden,
    'product_count': productos,
  };
}
