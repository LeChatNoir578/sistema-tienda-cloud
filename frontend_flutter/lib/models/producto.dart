import '../utils/categorias.dart';

/// Producto del inventario.
class Producto {
  const Producto({
    required this.id,
    required this.nombre,
    required this.cantidad,
    required this.precioVenta,
    required this.categoria,
    this.barcode,
    this.especificaciones,
    this.needsCompletion = false,
    this.isFreeItem = false,
    this.sku,
    this.marca,
    this.medida,
    this.ubicacion,
    this.shelfId,
    this.unidad = 'pza',
    this.empaque,
    this.proveedor,
    this.minimo,
    this.modulo,
    this.actualizadoEn,
  });

  final String id;
  final String nombre;
  final String? barcode;
  final int cantidad;
  final double precioVenta;
  final String categoria;
  final dynamic especificaciones;

  /// `true` cuando el producto se dio de alta en modo express y falta precio.
  final bool needsCompletion;

  /// `true` para productos libres / a granel (sin código, no descuentan stock).
  final bool isFreeItem;

  // Campos de ferretería (opcionales en otras tiendas).
  final String? sku;
  final String? marca;
  final String? medida;
  final String? ubicacion;
  final String? shelfId;
  final String unidad;
  final double? empaque;
  final String? proveedor;
  final double? minimo;

  /// Módulo dueño: retail, food, livestock o hardware (null = Tienda).
  final String? modulo;
  final DateTime? actualizadoEn;

  factory Producto.fromJson(Map<String, dynamic> json) {
    return Producto(
      id: (json['id'] ?? '').toString(),
      nombre: (json['nombre'] ?? 'Sin nombre').toString(),
      barcode: json['barcode'] as String?,
      cantidad: (json['cantidad'] as num?)?.toInt() ?? 0,
      precioVenta: (json['precio_venta'] as num?)?.toDouble() ?? 0,
      categoria: (json['categoria'] ?? '').toString().trim().isEmpty
          ? kCategoriaGeneral
          : json['categoria'].toString().trim(),
      especificaciones: json['especificaciones'],
      needsCompletion: json['needs_completion'] as bool? ?? false,
      isFreeItem: json['is_free_item'] as bool? ?? false,
      sku: json['sku'] as String?,
      marca: json['brand'] as String?,
      medida: json['size_spec'] as String?,
      ubicacion: json['location'] as String?,
      shelfId: (json['shelf_id'] ?? json['shelfId'])?.toString(),
      unidad: (json['unit_type'] ?? 'pza').toString(),
      empaque: (json['bulk_pack_size'] as num?)?.toDouble(),
      proveedor: json['supplier'] as String?,
      minimo: (json['min_stock'] as num?)?.toDouble(),
      modulo: json['modulo']?.toString(),
      actualizadoEn: DateTime.tryParse(
        (json['actualizado_en'] ?? '').toString(),
      )?.toLocal(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'nombre': nombre,
    'barcode': barcode,
    'cantidad': cantidad,
    'precio_venta': precioVenta,
    'categoria': categoria,
    'especificaciones': especificaciones,
    'needs_completion': needsCompletion,
    'is_free_item': isFreeItem,
    'sku': sku,
    'brand': marca,
    'size_spec': medida,
    'location': ubicacion,
    'shelf_id': shelfId,
    'unit_type': unidad,
    'bulk_pack_size': empaque,
    'supplier': proveedor,
    'min_stock': minimo,
    'modulo': modulo,
    'actualizado_en': actualizadoEn?.toIso8601String(),
  };

  Producto copyWith({
    int? cantidad,
    double? precioVenta,
    bool? needsCompletion,
    bool? isFreeItem,
    String? shelfId,
  }) {
    return Producto(
      id: id,
      nombre: nombre,
      barcode: barcode,
      cantidad: cantidad ?? this.cantidad,
      precioVenta: precioVenta ?? this.precioVenta,
      categoria: categoria,
      especificaciones: especificaciones,
      needsCompletion: needsCompletion ?? this.needsCompletion,
      isFreeItem: isFreeItem ?? this.isFreeItem,
      sku: sku,
      marca: marca,
      medida: medida,
      ubicacion: ubicacion,
      shelfId: shelfId ?? this.shelfId,
      unidad: unidad,
      empaque: empaque,
      proveedor: proveedor,
      minimo: minimo,
      modulo: modulo,
      actualizadoEn: actualizadoEn,
    );
  }

  /// Texto legible para especificaciones que pueden ser string o mapa.
  String get especificacionesTexto {
    final value = especificaciones;
    if (value == null) {
      return '';
    }
    if (value is Map) {
      return value.entries
          .where((entry) => entry.value != null)
          .map((entry) => '${entry.key}: ${entry.value}')
          .join(' · ');
    }
    return value.toString();
  }

  /// Texto editable para el modal de edición (una línea por clave).
  String get especificacionesEditables {
    final value = especificaciones;
    if (value == null) {
      return '';
    }
    if (value is Map) {
      return value.entries
          .where((entry) => entry.value != null)
          .map((entry) => '${entry.key}: ${entry.value}')
          .join('\n');
    }
    return value.toString();
  }

  bool get sinStock => cantidad <= 0;
  bool get stockBajo => cantidad > 0 && cantidad <= 5;

  /// Producto dado de alta en modo express que aún no tiene precio.
  bool get faltaPrecio => precioVenta <= 0 || needsCompletion;
}

/// Datos para crear un producto.
class ProductoInput {
  const ProductoInput({
    required this.nombre,
    required this.cantidad,
    required this.precioVenta,
    required this.categoria,
    this.barcode,
    this.especificaciones,
    this.isFreeItem = false,
    this.sku,
    this.marca,
    this.medida,
    this.ubicacion,
    this.shelfId,
    this.unidad = 'pza',
    this.empaque,
    this.proveedor,
    this.minimo,
    this.modulo,
  });

  final String nombre;
  final String? barcode;
  final int cantidad;
  final double precioVenta;
  final String categoria;
  final dynamic especificaciones;
  final bool isFreeItem;
  final String? sku;
  final String? marca;
  final String? medida;
  final String? ubicacion;
  final String? shelfId;
  final String unidad;
  final double? empaque;
  final String? proveedor;
  final double? minimo;
  final String? modulo;

  Map<String, dynamic> toJson() {
    return {
      'nombre': nombre,
      'barcode': barcode,
      'cantidad': cantidad,
      'precio_venta': precioVenta,
      'categoria': categoria,
      'especificaciones': especificaciones,
      'is_free_item': isFreeItem,
      'sku': ?sku,
      'brand': ?marca,
      'size_spec': ?medida,
      'location': ?ubicacion,
      'shelf_id': ?shelfId,
      'unit_type': unidad,
      'bulk_pack_size': ?empaque,
      'supplier': ?proveedor,
      'min_stock': ?minimo,
      'modulo': ?modulo,
    };
  }
}

/// Resultado del alta rápida (escáner + nombre).
class AltaExpressResult {
  const AltaExpressResult({required this.producto, required this.action});

  final Producto producto;

  /// `"created"` o `"incremented"`.
  final String action;

  bool get creado => action == 'created';
  bool get incrementado => action == 'incremented';
}

/// Resta aplicada a la cuenta (envase, descuento, devolución, etc.).
class Deduccion {
  const Deduccion({required this.motivo, required this.monto});

  final String motivo;
  final double monto;

  factory Deduccion.fromJson(Map<String, dynamic> json) {
    final rawMotivo = json['reason'] ?? json['motivo'];
    final rawMonto = json['amount'] ?? json['monto'];
    return Deduccion(
      motivo: (rawMotivo ?? 'Descuento').toString(),
      monto: rawMonto is num
          ? rawMonto.toDouble()
          : double.tryParse((rawMonto ?? '0').toString()) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {'reason': motivo, 'amount': monto};
}

/// Artículo dentro de una factura.
class FacturaItem {
  const FacturaItem({
    required this.nombre,
    required this.cantidad,
    required this.precioUnitario,
    this.productoId,
    this.barcode,
    this.isFreeItem = false,
    this.pesoKg,
  });

  final String? productoId;
  final String? barcode;
  final String nombre;
  final int cantidad;
  final double precioUnitario;

  /// Producto libre / a granel: no se descuenta inventario.
  final bool isFreeItem;
  final double? pesoKg;

  factory FacturaItem.fromJson(Map<String, dynamic> json) {
    return FacturaItem(
      productoId: json['producto_id'] as String?,
      nombre: (json['nombre'] ?? '').toString(),
      cantidad: (json['cantidad'] as num?)?.toInt() ?? 0,
      precioUnitario: (json['precio_unitario'] as num?)?.toDouble() ?? 0,
      isFreeItem: (json['is_free_item'] ?? json['isFreeItem'] ?? false) as bool,
      pesoKg:
          (json['peso_kg'] as num?)?.toDouble() ??
          (json['pesoKg'] as num?)?.toDouble(),
      barcode: (json['barcode'] ?? '').toString().trim().isEmpty
          ? null
          : (json['barcode'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'producto_id': productoId,
      'nombre': nombre,
      'cantidad': cantidad,
      'precio_unitario': precioUnitario,
      if (barcode != null && barcode!.isNotEmpty) 'barcode': barcode,
      'is_free_item': isFreeItem,
      if (pesoKg != null) 'peso_kg': pesoKg,
    };
  }
}

/// Factura (fase 2) devuelta por la API.
class Factura {
  const Factura({
    required this.id,
    required this.folio,
    required this.items,
    required this.total,
    this.subtotal = 0,
    this.deducciones = const <Deduccion>[],
    this.montoRecibido = 0,
    this.cambio = 0,
    this.fecha,
    this.diaStr,
    this.usuarioId,
  });

  final String id;
  final String folio;
  final List<FacturaItem> items;
  final double subtotal;
  final List<Deduccion> deducciones;

  /// Total final: subtotal menos restas, nunca negativo.
  final double total;
  final double montoRecibido;
  final double cambio;
  final DateTime? fecha;
  final String? diaStr;
  final String? usuarioId;

  factory Factura.fromJson(Map<String, dynamic> json) {
    final total = (json['total'] as num?)?.toDouble() ?? 0;
    final items = ((json['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((item) => FacturaItem.fromJson(Map<String, dynamic>.from(item)))
        .toList();
    final deducciones = ((json['deductions'] as List?) ?? const [])
        .whereType<Map>()
        .map((item) => Deduccion.fromJson(Map<String, dynamic>.from(item)))
        .toList();
    return Factura(
      id: (json['id'] ?? '').toString(),
      folio: (json['folio'] ?? '').toString(),
      items: items,
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? total,
      deducciones: deducciones,
      total: total,
      montoRecibido: (json['monto_recibido'] as num?)?.toDouble() ?? total,
      cambio: (json['cambio'] as num?)?.toDouble() ?? 0,
      fecha: DateTime.tryParse((json['fecha'] ?? '').toString())?.toLocal(),
      diaStr: json['dia_str'] as String?,
      usuarioId: json['usuario_id'] as String?,
    );
  }
}
