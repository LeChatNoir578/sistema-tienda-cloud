/// Catálogo oficial de categorías de tienda (selección de un toque).
const String kCategoriaGeneral = 'General / Otros';

const List<String> kCategoriasTienda = <String>[
  'Chicles en general',
  'Pastillas',
  'Focos',
  'Bimbo',
  'Sabritas',
  'Sabritas Leo',
  'Barcel',
  'Galletas Gamesa',
  'Tortillas en general',
  'Coca-Cola',
  'Pepsi',
  'General / Otros',
];

/// Pre-selección inteligente de categoría según el nombre escrito.
///
/// Si el nombre contiene palabras conocidas se sugiere esa categoría; si no,
/// se devuelve [kCategoriaGeneral]. El usuario siempre puede cambiarla con un
/// toque.
String sugerirCategoria(String nombre) {
  final t = nombre.toLowerCase();
  bool has(String k) => t.contains(k);

  // Específicos primero (Sabritas Leo es más específico que Sabritas).
  if (has('sabritas leo') || (has('sabritas') && has('leo'))) {
    return 'Sabritas Leo';
  }
  if (has('coca')) return 'Coca-Cola';
  if (has('pepsi')) return 'Pepsi';
  if (has('bimbo')) return 'Bimbo';
  if (has('sabritas')) return 'Sabritas';
  if (has('barcel')) return 'Barcel';
  if (has('gamesa')) return 'Galletas Gamesa';
  if (has('chicle')) return 'Chicles en general';
  if (has('tortilla')) return 'Tortillas en general';
  if (has('foco')) return 'Focos';
  if (has('pastilla')) return 'Pastillas';
  return kCategoriaGeneral;
}


/// Ordena alfabéticamente dejando `General / Otros` al final (sin duplicados).
List<String> ordenarCategorias(Iterable<String> categorias) {
  final vistas = <String>{};
  final lista = <String>[];
  for (final categoria in categorias) {
    final limpia = categoria.trim();
    if (limpia.isEmpty) {
      continue;
    }
    final clave = limpia.toLowerCase();
    if (vistas.add(clave)) {
      lista.add(limpia);
    }
  }
  final generales = lista.where((c) => c == kCategoriaGeneral).toList();
  final resto = lista.where((c) => c != kCategoriaGeneral).toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return [...resto, ...generales];
}
