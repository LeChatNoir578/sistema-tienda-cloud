// Modelos de los cortes de venta y del histórico de ganancias.

double _double(dynamic value) {
  if (value is num) {
    return value.toDouble();
  }
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

int _int(dynamic value) {
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

String _text(dynamic value) => value?.toString() ?? '';

/// Totales de un periodo (hoy, semana o mes).
class ResumenPeriodo {
  const ResumenPeriodo({
    this.totalDinero = 0,
    this.numeroVentas = 0,
    this.productosVendidos = 0,
  });

  final double totalDinero;
  final int numeroVentas;
  final int productosVendidos;

  bool get vacio => numeroVentas <= 0;

  factory ResumenPeriodo.fromJson(Map<String, dynamic> json) {
    return ResumenPeriodo(
      totalDinero: _double(json['total_dinero']),
      numeroVentas: _int(json['numero_ventas']),
      productosVendidos: _int(json['productos_vendidos']),
    );
  }
}

/// Total cobrado en un día de la semana en curso.
class DesgloseDia {
  const DesgloseDia({
    required this.fecha,
    required this.diaNombre,
    required this.total,
  });

  final String fecha;
  final String diaNombre;
  final double total;

  DateTime? get fechaLocal => DateTime.tryParse(fecha);

  factory DesgloseDia.fromJson(Map<String, dynamic> json) {
    return DesgloseDia(
      fecha: _text(json['fecha']),
      diaNombre: _text(json['dia_nombre']),
      total: _double(json['total']),
    );
  }
}

/// Resumen de la semana actual con el desglose de lunes a domingo.
class SemanaResumen extends ResumenPeriodo {
  const SemanaResumen({
    super.totalDinero,
    super.numeroVentas,
    super.productosVendidos,
    this.desglosePorDia = const <DesgloseDia>[],
  });

  final List<DesgloseDia> desglosePorDia;

  factory SemanaResumen.fromJson(Map<String, dynamic> json) {
    return SemanaResumen(
      totalDinero: _double(json['total_dinero']),
      numeroVentas: _int(json['numero_ventas']),
      productosVendidos: _int(json['productos_vendidos']),
      desglosePorDia: ((json['desglose_por_dia'] as List?) ?? const [])
          .whereType<Map>()
          .map((item) => DesgloseDia.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
    );
  }
}

/// Producto vendido dentro de una cuenta ya cobrada.
class VentaItemDetalle {
  const VentaItemDetalle({
    required this.nombre,
    required this.cantidad,
    required this.precioUnitario,
    required this.subtotal,
    this.productoId,
  });

  final String? productoId;
  final String nombre;
  final int cantidad;
  final double precioUnitario;
  final double subtotal;

  factory VentaItemDetalle.fromJson(Map<String, dynamic> json) {
    final cantidad = _int(json['cantidad']);
    final precio = _double(json['precio_unitario']);
    return VentaItemDetalle(
      productoId: json['producto_id'] as String?,
      nombre: _text(json['nombre']),
      cantidad: cantidad,
      precioUnitario: precio,
      subtotal: json['subtotal'] == null
          ? cantidad * precio
          : _double(json['subtotal']),
    );
  }
}

/// Cuenta cobrada que se muestra en la lista de tickets recientes.
class CuentaReciente {
  const CuentaReciente({
    required this.id,
    required this.folio,
    required this.hora,
    required this.diaStr,
    required this.unidades,
    required this.total,
    required this.montoRecibido,
    required this.cambio,
    required this.items,
    this.fecha,
    this.creadoPor,
  });

  final String id;
  final String folio;
  final String hora;
  final String diaStr;
  final int unidades;
  final double total;
  final double montoRecibido;
  final double cambio;
  final List<VentaItemDetalle> items;
  final DateTime? fecha;

  /// Quién cobró la venta ("Ana", "Dueño").
  final String? creadoPor;

  factory CuentaReciente.fromJson(Map<String, dynamic> json) {
    final fecha = DateTime.tryParse(_text(json['fecha']))?.toLocal();
    final hora = _text(json['hora']);
    return CuentaReciente(
      id: _text(json['id']),
      folio: _text(json['folio']),
      hora: hora.isNotEmpty
          ? hora
          : fecha == null
          ? ''
          : '${fecha.hour.toString().padLeft(2, '0')}:'
                '${fecha.minute.toString().padLeft(2, '0')}',
      diaStr: _text(json['dia_str']),
      unidades: _int(json['unidades']),
      total: _double(json['total']),
      montoRecibido: _double(json['monto_recibido']),
      cambio: _double(json['cambio']),
      creadoPor: json['created_by']?.toString(),
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (item) =>
                VentaItemDetalle.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(),
      fecha: fecha,
    );
  }
}

/// Respuesta completa de `GET /reportes/resumen`.
class ResumenReportes {
  const ResumenReportes({
    required this.hoy,
    required this.semanaActual,
    required this.mesActual,
    required this.ultimasCuentas,
  });

  final ResumenPeriodo hoy;
  final SemanaResumen semanaActual;
  final ResumenPeriodo mesActual;
  final List<CuentaReciente> ultimasCuentas;

  factory ResumenReportes.fromJson(Map<String, dynamic> json) {
    final semana = json['semana_actual'];
    final mes = json['mes_actual'];
    final hoy = json['hoy'];
    return ResumenReportes(
      hoy: hoy is Map
          ? ResumenPeriodo.fromJson(Map<String, dynamic>.from(hoy))
          : const ResumenPeriodo(),
      semanaActual: semana is Map
          ? SemanaResumen.fromJson(Map<String, dynamic>.from(semana))
          : const SemanaResumen(),
      mesActual: mes is Map
          ? ResumenPeriodo.fromJson(Map<String, dynamic>.from(mes))
          : const ResumenPeriodo(),
      ultimasCuentas: ((json['ultimas_cuentas'] as List?) ?? const [])
          .whereType<Map>()
          .map(
            (item) => CuentaReciente.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(),
    );
  }
}

/// Semana o mes anterior usado para comparar el negocio.
class HistoricoItem {
  const HistoricoItem({
    required this.periodo,
    required this.etiqueta,
    required this.totalDinero,
    required this.numeroVentas,
    required this.productosVendidos,
  });

  final String periodo;
  final String etiqueta;
  final double totalDinero;
  final int numeroVentas;
  final int productosVendidos;

  factory HistoricoItem.fromJson(Map<String, dynamic> json) {
    return HistoricoItem(
      periodo: _text(json['periodo']),
      etiqueta: _text(json['etiqueta']),
      totalDinero: _double(json['total_dinero']),
      numeroVentas: _int(json['numero_ventas']),
      productosVendidos: _int(json['productos_vendidos']),
    );
  }
}
