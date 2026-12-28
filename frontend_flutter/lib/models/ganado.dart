/// Tipos de siguiente movimiento disponibles en Ganado.
const List<String> kNextStepsGanado = <String>[
  'Destete',
  'Vacunación',
  'Empadre',
  'Engorda',
  'Venta',
  'Otro',
];

String? _textoOpcional(dynamic valor) {
  final texto = valor?.toString().trim();
  if (texto == null || texto.isEmpty) return null;
  return texto;
}

/// Fecha de calendario sin desfase de zona horaria (YYYY-MM-DD...).
DateTime? _fechaDia(dynamic valor) {
  final texto = (valor ?? '').toString().trim();
  if (texto.isEmpty) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(texto);
  if (match != null) {
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    );
  }
  return DateTime.tryParse(texto)?.toLocal();
}

String dosDigitos(int valor) => valor.toString().padLeft(2, '0');

/// Fecha corta de calendario: 15/02.
String formatoFechaCorta(DateTime? fecha) {
  if (fecha == null) return '';
  return '${dosDigitos(fecha.day)}/${dosDigitos(fecha.month)}';
}

/// Fecha completa de calendario: 15/02/2027.
String formatoFechaDia(DateTime? fecha) {
  if (fecha == null) return '';
  return '${dosDigitos(fecha.day)}/${dosDigitos(fecha.month)}/${fecha.year}';
}

/// Fecha para enviar al backend (sin hora ni zona): YYYY-MM-DD.
String formatoFechaApi(DateTime? fecha) {
  if (fecha == null) return '';
  return '${fecha.year.toString().padLeft(4, '0')}-'
      '${dosDigitos(fecha.month)}-${dosDigitos(fecha.day)}';
}

/// Etiqueta legible del sexo del animal.
String etiquetaSexoGanado(String sexo) => switch (sexo) {
  'female' => 'Hembra',
  'male' => 'Macho',
  _ => 'Sin definir',
};

/// Texto del siguiente paso: "Siguiente paso: Destete — 15/02".
String formatearSiguientePaso({String? paso, DateTime? fecha, String? nota}) {
  final limpio = paso?.trim() ?? '';
  if (limpio.isEmpty) return 'Sin siguiente paso';
  final conFecha = fecha == null
      ? 'Siguiente paso: $limpio'
      : 'Siguiente paso: $limpio — ${formatoFechaCorta(fecha)}';
  final detalle = nota?.trim() ?? '';
  return detalle.isEmpty ? conFecha : '$conFecha · $detalle';
}

/// Cabeza de ganado del rancho.
class Animal {
  const Animal({
    required this.id,
    this.tagId,
    this.especie = 'Borrego',
    this.raza = '',
    this.pesoKg = 0,
    this.nacimiento,
    this.fotoBase64,
    this.notas,
    this.estado = 'active',
    this.precioVenta,
    this.vendidoEn,
    this.comprador,
    this.notasVenta,
    this.sexo = 'unknown',
    this.madreId,
    this.padreId,
    this.crias = 0,
    this.nextStep,
    this.nextStepNote,
    this.nextStepDate,
  });

  final String id;
  final String? tagId;
  final String especie;
  final String raza;
  final double pesoKg;
  final DateTime? nacimiento;
  final String? fotoBase64;
  final String? notas;
  final String estado; // active | sold | archived
  final double? precioVenta;
  final DateTime? vendidoEn;
  final String? comprador;
  final String? notasVenta;
  final String sexo; // female | male | unknown
  final String? madreId;
  final String? padreId;
  final int crias;
  final String? nextStep;
  final String? nextStepNote;
  final DateTime? nextStepDate;

  bool get vendido => estado == 'sold';

  String get nombreCorto =>
      (tagId == null || tagId!.isEmpty) ? especie : tagId!;

  String get textoSiguientePaso =>
      formatearSiguientePaso(paso: nextStep, fecha: nextStepDate, nota: nextStepNote);

  Animal copyWith({
    int? crias,
    String? nextStep,
    String? nextStepNote,
    DateTime? nextStepDate,
  }) {
    return Animal(
      id: id,
      tagId: tagId,
      especie: especie,
      raza: raza,
      pesoKg: pesoKg,
      nacimiento: nacimiento,
      fotoBase64: fotoBase64,
      notas: notas,
      estado: estado,
      precioVenta: precioVenta,
      vendidoEn: vendidoEn,
      comprador: comprador,
      notasVenta: notasVenta,
      sexo: sexo,
      madreId: madreId,
      padreId: padreId,
      crias: crias ?? this.crias,
      nextStep: nextStep ?? this.nextStep,
      nextStepNote: nextStepNote ?? this.nextStepNote,
      nextStepDate: nextStepDate ?? this.nextStepDate,
    );
  }

  factory Animal.fromJson(Map<String, dynamic> json) {
    DateTime? fecha(String clave) =>
        DateTime.tryParse((json[clave] ?? '').toString())?.toLocal();
    double num_(String clave) => (json[clave] as num?)?.toDouble() ?? 0;
    return Animal(
      id: (json['id'] ?? '').toString(),
      tagId: json['tag_id']?.toString(),
      especie: (json['species'] ?? 'Borrego').toString(),
      raza: (json['breed'] ?? '').toString(),
      pesoKg: num_('weight_kg'),
      nacimiento: fecha('birth_date'),
      fotoBase64: json['photo_base64']?.toString(),
      notas: json['notes']?.toString(),
      estado: (json['status'] ?? 'active').toString(),
      precioVenta: json['sale_price'] == null
          ? null
          : (json['sale_price'] as num).toDouble(),
      vendidoEn: fecha('sold_at'),
      comprador: json['buyer_name']?.toString(),
      notasVenta: json['sale_notes']?.toString(),
      sexo: (json['sex'] ?? 'unknown').toString(),
      madreId: json['mother_id']?.toString(),
      padreId: json['father_id']?.toString(),
      crias: (json['offspring_count'] as num?)?.toInt() ?? 0,
      nextStep: _textoOpcional(json['next_step']),
      nextStepNote: _textoOpcional(json['next_step_note']),
      nextStepDate: _fechaDia(json['next_step_date']),
    );
  }
}

/// Cría ligera del historial de un animal.
class Cria {
  const Cria({
    required this.id,
    this.tagId,
    this.especie = '',
    this.raza = '',
    this.sexo = 'unknown',
    this.nacimiento,
    this.pesoKg = 0,
    this.fotoBase64,
    this.estado = 'active',
    this.precioVenta,
    this.nextStep,
    this.nextStepNote,
    this.nextStepDate,
  });

  final String id;
  final String? tagId;
  final String especie;
  final String raza;
  final String sexo;
  final DateTime? nacimiento;
  final double pesoKg;
  final String? fotoBase64;
  final String estado;
  final double? precioVenta;
  final String? nextStep;
  final String? nextStepNote;
  final DateTime? nextStepDate;

  String get nombreCorto =>
      (tagId == null || tagId!.isEmpty) ? especie : tagId!;

  factory Cria.fromJson(Map<String, dynamic> json) {
    return Cria(
      id: (json['id'] ?? '').toString(),
      tagId: json['tag_id']?.toString(),
      especie: (json['species'] ?? '').toString(),
      raza: (json['breed'] ?? '').toString(),
      sexo: (json['sex'] ?? 'unknown').toString(),
      nacimiento: DateTime.tryParse(
        (json['birth_date'] ?? '').toString(),
      )?.toLocal(),
      pesoKg: (json['weight_kg'] as num?)?.toDouble() ?? 0,
      fotoBase64: json['photo_base64']?.toString(),
      estado: (json['status'] ?? 'active').toString(),
      precioVenta: json['sale_price'] == null
          ? null
          : (json['sale_price'] as num).toDouble(),
      nextStep: _textoOpcional(json['next_step']),
      nextStepNote: _textoOpcional(json['next_step_note']),
      nextStepDate: _fechaDia(json['next_step_date']),
    );
  }
}

/// Resumen ligero de madre/padre devuelto por `/livestock/{id}/lineage`.
class AnimalResumen {
  const AnimalResumen({
    required this.id,
    this.tagId,
    this.especie = '',
    this.raza = '',
    this.sexo = 'unknown',
    this.estado = 'active',
    this.nacimiento,
    this.fotoBase64,
    this.nextStep,
    this.nextStepNote,
    this.nextStepDate,
  });

  final String id;
  final String? tagId;
  final String especie;
  final String raza;
  final String sexo;
  final String estado;
  final DateTime? nacimiento;
  final String? fotoBase64;
  final String? nextStep;
  final String? nextStepNote;
  final DateTime? nextStepDate;

  String get nombreCorto =>
      (tagId == null || tagId!.isEmpty) ? especie : tagId!;

  factory AnimalResumen.fromJson(Map<String, dynamic> json) {
    return AnimalResumen(
      id: (json['id'] ?? '').toString(),
      tagId: json['tag_id']?.toString(),
      especie: (json['species'] ?? '').toString(),
      raza: (json['breed'] ?? '').toString(),
      sexo: (json['sex'] ?? 'unknown').toString(),
      estado: (json['status'] ?? 'active').toString(),
      nacimiento: DateTime.tryParse(
        (json['birth_date'] ?? '').toString(),
      )?.toLocal(),
      fotoBase64: json['photo_base64']?.toString(),
      nextStep: _textoOpcional(json['next_step']),
      nextStepNote: _textoOpcional(json['next_step_note']),
      nextStepDate: _fechaDia(json['next_step_date']),
    );
  }
}

/// Linaje completo de un animal: padres, animal actual y crías.
class Lineaje {
  const Lineaje({
    required this.animal,
    this.madre,
    this.padre,
    this.crias = const <Cria>[],
  });

  final Animal animal;
  final AnimalResumen? madre;
  final AnimalResumen? padre;
  final List<Cria> crias;

  factory Lineaje.fromJson(Map<String, dynamic> json) {
    AnimalResumen? resumen(dynamic valor) {
      if (valor is! Map) return null;
      return AnimalResumen.fromJson(Map<String, dynamic>.from(valor));
    }

    final animalJson = json['animal'] is Map
        ? Map<String, dynamic>.from(json['animal'] as Map)
        : <String, dynamic>{};
    final criasJson = json['offspring'];
    return Lineaje(
      animal: Animal.fromJson(animalJson),
      madre: resumen(json['mother']),
      padre: resumen(json['father']),
      crias: criasJson is List
          ? criasJson
                .whereType<Map>()
                .map((e) => Cria.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : const <Cria>[],
    );
  }
}

/// Nodo del árbol de descendencia (raíz → crías → nietos).
class ArbolAnimal {
  const ArbolAnimal({
    required this.id,
    this.tagId,
    this.especie = 'Borrego',
    this.raza = '',
    this.sexo = 'unknown',
    this.nacimiento,
    this.pesoKg = 0,
    this.fotoBase64,
    this.estado = 'active',
    this.nextStep,
    this.nextStepNote,
    this.nextStepDate,
    this.crias = 0,
    this.hijos = const <ArbolAnimal>[],
  });

  final String id;
  final String? tagId;
  final String especie;
  final String raza;
  final String sexo;
  final DateTime? nacimiento;
  final double pesoKg;
  final String? fotoBase64;
  final String estado;
  final String? nextStep;
  final String? nextStepNote;
  final DateTime? nextStepDate;
  final int crias;
  final List<ArbolAnimal> hijos;

  String get nombreCorto =>
      (tagId == null || tagId!.isEmpty) ? especie : tagId!;

  bool get tieneDescendencia => hijos.isNotEmpty;

  String get textoSiguientePaso =>
      formatearSiguientePaso(paso: nextStep, fecha: nextStepDate, nota: nextStepNote);

  Animal toAnimal() {
    return Animal(
      id: id,
      tagId: tagId,
      especie: especie,
      raza: raza,
      pesoKg: pesoKg,
      nacimiento: nacimiento,
      fotoBase64: fotoBase64,
      estado: estado,
      sexo: sexo,
      crias: crias,
      nextStep: nextStep,
      nextStepNote: nextStepNote,
      nextStepDate: nextStepDate,
    );
  }

  factory ArbolAnimal.fromJson(Map<String, dynamic> json) {
    final children = json['children'];
    return ArbolAnimal(
      id: (json['id'] ?? '').toString(),
      tagId: json['tag_id']?.toString(),
      especie: (json['species'] ?? 'Borrego').toString(),
      raza: (json['breed'] ?? '').toString(),
      sexo: (json['sex'] ?? 'unknown').toString(),
      nacimiento: DateTime.tryParse(
        (json['birth_date'] ?? '').toString(),
      )?.toLocal(),
      pesoKg: (json['weight_kg'] as num?)?.toDouble() ?? 0,
      fotoBase64: json['photo_base64']?.toString(),
      estado: (json['status'] ?? 'active').toString(),
      nextStep: _textoOpcional(json['next_step']),
      nextStepNote: _textoOpcional(json['next_step_note']),
      nextStepDate: _fechaDia(json['next_step_date']),
      crias: (json['offspring_count'] as num?)?.toInt() ?? 0,
      hijos: children is List
          ? children
                .whereType<Map>()
                .map((e) => ArbolAnimal.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : const <ArbolAnimal>[],
    );
  }

  factory ArbolAnimal.fromAnimal(
    Animal animal, {
    List<ArbolAnimal> hijos = const <ArbolAnimal>[],
  }) {
    return ArbolAnimal(
      id: animal.id,
      tagId: animal.tagId,
      especie: animal.especie,
      raza: animal.raza,
      sexo: animal.sexo,
      nacimiento: animal.nacimiento,
      pesoKg: animal.pesoKg,
      fotoBase64: animal.fotoBase64,
      estado: animal.estado,
      nextStep: animal.nextStep,
      nextStepNote: animal.nextStepNote,
      nextStepDate: animal.nextStepDate,
      crias: animal.crias,
      hijos: hijos,
    );
  }

  factory ArbolAnimal.fromCria(
    Cria cria, {
    List<ArbolAnimal> hijos = const <ArbolAnimal>[],
  }) {
    return ArbolAnimal(
      id: cria.id,
      tagId: cria.tagId,
      especie: cria.especie,
      raza: cria.raza,
      sexo: cria.sexo,
      nacimiento: cria.nacimiento,
      pesoKg: cria.pesoKg,
      fotoBase64: cria.fotoBase64,
      estado: cria.estado,
      nextStep: cria.nextStep,
      nextStepNote: cria.nextStepNote,
      nextStepDate: cria.nextStepDate,
      crias: hijos.length,
      hijos: hijos,
    );
  }
}

/// Respuesta de `/livestock/{id}/tree`.
class ArbolGanadoRespuesta {
  const ArbolGanadoRespuesta({required this.raiz});

  final ArbolAnimal raiz;

  factory ArbolGanadoRespuesta.fromJson(Map<String, dynamic> json) {
    final root = json['root'];
    if (root is! Map) {
      throw const FormatException('El árbol no tiene raíz.');
    }
    return ArbolGanadoRespuesta(
      raiz: ArbolAnimal.fromJson(Map<String, dynamic>.from(root)),
    );
  }
}

/// Pastura, alimento, medicamento o herramienta.
class Insumo {
  const Insumo({
    required this.id,
    required this.nombre,
    this.categoria = 'Pastura',
    this.cantidad = 0,
    this.unidad = 'paca',
    this.minimo = 0,
  });

  final String id;
  final String nombre;
  final String categoria;
  final double cantidad;
  final String unidad;
  final double minimo;

  bool get bajo => cantidad <= minimo;

  factory Insumo.fromJson(Map<String, dynamic> json) {
    return Insumo(
      id: (json['id'] ?? '').toString(),
      nombre: (json['name'] ?? '').toString(),
      categoria: (json['category'] ?? 'Pastura').toString(),
      cantidad: (json['quantity'] as num?)?.toDouble() ?? 0,
      unidad: (json['unit'] ?? 'paca').toString(),
      minimo: (json['min_stock'] as num?)?.toDouble() ?? 0,
    );
  }
}
