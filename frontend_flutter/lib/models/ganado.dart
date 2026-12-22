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

  bool get vendido => estado == 'sold';

  String get nombreCorto =>
      (tagId == null || tagId!.isEmpty) ? especie : tagId!;

  Animal copyWith({int? crias}) {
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
    this.estado = 'active',
    this.precioVenta,
  });

  final String id;
  final String? tagId;
  final String especie;
  final String raza;
  final String sexo;
  final DateTime? nacimiento;
  final double pesoKg;
  final String estado;
  final double? precioVenta;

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
      estado: (json['status'] ?? 'active').toString(),
      precioVenta: json['sale_price'] == null
          ? null
          : (json['sale_price'] as num).toDouble(),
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
  });

  final String id;
  final String? tagId;
  final String especie;
  final String raza;
  final String sexo;
  final String estado;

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
