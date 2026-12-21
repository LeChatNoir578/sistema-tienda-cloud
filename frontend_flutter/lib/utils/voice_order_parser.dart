import 'dart:math' as math;

import '../models/producto.dart';

/// Renglón detectado por dictado (producto del catálogo + cantidad).
class VoiceCartItem {
  VoiceCartItem({required this.producto, required this.cantidad});

  final Producto producto;
  int cantidad;

  double get subtotal => producto.precioVenta * cantidad;
}

/// Texto dictado que no se encontró en el catálogo.
class VoiceUnmatched {
  VoiceUnmatched({required this.texto, required this.cantidad});

  final String texto;
  final int cantidad;
}

/// Resultado del dictado ya interpretado.
class VoiceParseResult {
  VoiceParseResult({
    required this.transcripcion,
    required this.items,
    required this.noEncontrados,
  });

  final String transcripcion;
  final List<VoiceCartItem> items;
  final List<VoiceUnmatched> noEncontrados;

  bool get vacio => items.isEmpty && noEncontrados.isEmpty;

  double get total =>
      items.fold<double>(0, (suma, item) => suma + item.subtotal);
}

/// Números hablados (español e inglés) y cantidades comunes de tienda.
const Map<String, int> _numeros = <String, int>{
  // español
  'un': 1, 'uno': 1, 'una': 1,
  'dos': 2, 'tres': 3, 'cuatro': 4, 'cinco': 5, 'seis': 6,
  'siete': 7, 'ocho': 8, 'nueve': 9, 'diez': 10,
  'once': 11, 'doce': 12, 'trece': 13, 'catorce': 14, 'quince': 15,
  'veinte': 20,
  // inglés
  'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6,
  'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12,
};

/// Minúsculas y sin acentos (la ñ se conserva como n para comparar).
String normalizarVoz(String texto) {
  const con = 'áàäâãéèëêíìïîóòöôõúùüûñç';
  const sin = 'aaaaaeeeeiiiiooooouuuunc';
  final buffer = StringBuffer();
  for (final rune in texto.toLowerCase().runes) {
    final caracter = String.fromCharCode(rune);
    final index = con.indexOf(caracter);
    buffer.write(index == -1 ? caracter : sin[index]);
  }
  return buffer
      .toString()
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Convierte una palabra hablada o dígitos en número. `null` si no aplica.
int? numeroHablado(String token) {
  final limpio = token.trim();
  if (limpio.isEmpty) {
    return null;
  }
  final directo = int.tryParse(limpio);
  if (directo != null) {
    return directo;
  }
  return _numeros[normalizarVoz(limpio)];
}

/// Busca el mejor producto del catálogo para un texto dictado.
Producto? buscarProductoDictado(String query, List<Producto> productos) {
  final q = normalizarVoz(query);
  if (q.isEmpty) {
    return null;
  }
  final qCompacto = q.replaceAll(' ', '');

  Producto? mejor;
  double mejorPuntaje = 0;

  for (final producto in productos) {
    final nombre = normalizarVoz(producto.nombre);
    if (nombre.isEmpty) {
      continue;
    }
    if (nombre == q) {
      return producto;
    }
    if (nombre.contains(q) || q.contains(nombre)) {
      return producto;
    }
    final compacto = nombre.replaceAll(' ', '');
    if (compacto.contains(qCompacto) || qCompacto.contains(compacto)) {
      return producto;
    }

    // Similitud por palabras: exacta, plural o por prefijo
    // ("huevos"~"huevo", "600"~"600ml").
    final tokensQ = q.split(' ').toSet();
    final tokensN = nombre.split(' ').toSet();
    var comunes = 0;
    for (final tq in tokensQ) {
      for (final tn in tokensN) {
        final a = _raizToken(tq);
        final b = _raizToken(tn);
        final parecido =
            a == b ||
            (a.length >= 3 &&
                b.length >= 3 &&
                (a.startsWith(b) || b.startsWith(a))) ||
            similitudToken(a, b) >= 0.62;
        if (parecido) {
          comunes += 1;
          break;
        }
      }
    }
    // Se mide qué parte de lo dicho coincidió (frases cortas como "cocas").
    final puntaje = comunes / math.max(tokensQ.length, 1);
    if (puntaje > mejorPuntaje) {
      mejorPuntaje = puntaje;
      mejor = producto;
    }
  }

  return mejorPuntaje >= 0.5 ? mejor : null;
}

/// Clave fonética aproximada del español: "vidrio" y "video" se acercan.
String claveFonetica(String token) {
  var t = token;
  t = t.replaceAll('h', '');
  t = t.replaceAll('qu', 'k');
  t = t.replaceAll('ll', 'y');
  t = t.replaceAll('v', 'b');
  t = t.replaceAll('z', 's');
  t = t.replaceAll('c', 'k');
  t = t.replaceAll('y', 'i');
  t = t.replaceAll('g', 'j');
  return t;
}

/// Distancia de edición (Levenshtein) simple.
int distanciaEdicion(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var anterior = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final actual = List<int>.filled(b.length + 1, 0);
    actual[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final costo = a[i - 1] == b[j - 1] ? 0 : 1;
      final min = [
        actual[j - 1] + 1,
        anterior[j] + 1,
        anterior[j - 1] + costo,
      ].reduce((x, y) => x < y ? x : y);
      actual[j] = min;
    }
    anterior = actual;
  }
  return anterior[b.length];
}

/// Similitud 0..1 entre dos palabras (cruda y fonética, se queda la mejor).
double similitudToken(String a, String b) {
  if (a == b) return 1;
  final maxLen = a.length > b.length ? a.length : b.length;
  if (maxLen == 0) return 1;
  final cruda = 1 - distanciaEdicion(a, b) / maxLen;
  final fonetica =
      1 - distanciaEdicion(claveFonetica(a), claveFonetica(b)) / maxLen;
  return cruda > fonetica ? cruda : fonetica;
}

/// Quita una "s" final para comparar singular/plural ("huevos" -> "huevo").
String _raizToken(String token) {
  if (token.length > 3 && token.endsWith('s')) {
    return token.substring(0, token.length - 1);
  }
  return token;
}

/// Interpreta una frase dictada ("dos doritos y una coca") contra el catálogo.
/// Separa una frase en (cantidad, texto del producto).
List<(int, String)> partesDictadas(String texto) {
  // Se separa el texto ORIGINAL (normalizar quitaría las comas).
  final preparado = texto
      .toLowerCase()
      .replaceAll('media docena', '6')
      .replaceAll('docena', '12');

  // Separa varios productos: comas, "y", "más", "con", "and".
  final partes = preparado
      .split(RegExp(r',|\by\b|\bmas\b|\bmás\b|\bcon\b|\band\b|\bplus\b'))
      .map(normalizarVoz)
      .where((parte) => parte.isNotEmpty);

  final salida = <(int, String)>[];
  for (final parte in partes) {
    final tokens = parte
        .split(' ')
        .where((t) => t.isNotEmpty && t != 'x' && t != 'por' && t != 'de')
        .toList();
    if (tokens.isEmpty) {
      continue;
    }
    var cantidad = 1;
    var inicio = 0;
    final numero = numeroHablado(tokens.first);
    if (numero != null) {
      cantidad = numero;
      inicio = 1;
    }
    final query = tokens.sublist(inicio).join(' ').trim();
    if (query.isNotEmpty) {
      salida.add((cantidad, query));
    }
  }
  return salida;
}

VoiceParseResult parseVoiceOrder(String texto, List<Producto> productos) {
  final items = <VoiceCartItem>[];
  final noEncontrados = <VoiceUnmatched>[];

  for (final (cantidad, query) in partesDictadas(texto)) {
    final producto = buscarProductoDictado(query, productos);
    if (producto == null) {
      noEncontrados.add(VoiceUnmatched(texto: query, cantidad: cantidad));
      continue;
    }
    final existente = items.indexWhere((i) => i.producto.id == producto.id);
    if (existente >= 0) {
      items[existente].cantidad += cantidad;
    } else {
      items.add(VoiceCartItem(producto: producto, cantidad: cantidad));
    }
  }

  return VoiceParseResult(
    transcripcion: texto,
    items: items,
    noEncontrados: noEncontrados,
  );
}

/// Una coincidencia del catálogo con su puntaje (0..1).
class CoincidenciaVoz {
  CoincidenciaVoz({
    required this.producto,
    required this.puntaje,
    required this.razon,
  });

  final Producto producto;
  final double puntaje;

  /// exacta | contiene | compacta | palabras
  final String razon;
}

/// Productos que se parecen a lo dictado, ordenados de mejor a peor.
List<CoincidenciaVoz> coincidenciasProducto(
  String query,
  List<Producto> productos, {
  int max = 6,
}) {
  final q = normalizarVoz(query);
  if (q.isEmpty) {
    return const <CoincidenciaVoz>[];
  }
  final qCompacto = q.replaceAll(' ', '');
  final tokensQ = q.split(' ').toSet();
  final salida = <CoincidenciaVoz>[];

  for (final producto in productos) {
    final nombre = normalizarVoz(producto.nombre);
    if (nombre.isEmpty) {
      continue;
    }
    double puntaje;
    String razon;

    if (nombre == q) {
      puntaje = 1;
      razon = 'exacta';
    } else if (nombre.contains(q) || q.contains(nombre)) {
      puntaje = 0.9;
      razon = 'contiene';
    } else {
      final compacto = nombre.replaceAll(' ', '');
      if (compacto.contains(qCompacto) || qCompacto.contains(compacto)) {
        puntaje = 0.8;
        razon = 'compacta';
      } else {
        final tokensN = nombre.split(' ').toSet();
        var comunes = 0;
        for (final tq in tokensQ) {
          for (final tn in tokensN) {
            final a = _raizToken(tq);
            final b = _raizToken(tn);
            if (a == b ||
                (a.length >= 3 &&
                    b.length >= 3 &&
                    (a.startsWith(b) || b.startsWith(a))) ||
                similitudToken(a, b) >= 0.62) {
              comunes += 1;
              break;
            }
          }
        }
        puntaje = comunes / (tokensQ.isEmpty ? 1 : tokensQ.length);
        razon = 'palabras';
      }
    }

    if (puntaje >= 0.35) {
      salida.add(
        CoincidenciaVoz(
          producto: producto,
          puntaje: puntaje,
          razon: razon,
        ),
      );
    }
  }

  salida.sort((a, b) => b.puntaje.compareTo(a.puntaje));
  return salida.take(max).toList();
}

/// Sugerencia para una palabra ambigua del dictado.
class SugerenciaVoz {
  SugerenciaVoz({
    required this.consulta,
    required this.cantidad,
    required this.opciones,
  });

  final String consulta;
  final int cantidad;
  final List<Producto> opciones;
}

/// Resultado de resolver un dictado: qué agregar, qué sugerir y qué falta.
class ResolucionVoz {
  ResolucionVoz({
    required this.agregar,
    required this.sugerencias,
    required this.noEncontrados,
  });

  final List<VoiceCartItem> agregar;
  final List<SugerenciaVoz> sugerencias;
  final List<VoiceUnmatched> noEncontrados;
}

/// Decide automáticamente entre agregar, sugerir o marcar como no encontrado.
ResolucionVoz resolverDictadoVoz(String texto, List<Producto> productos) {
  final agregar = <VoiceCartItem>[];
  final sugerencias = <SugerenciaVoz>[];
  final noEncontrados = <VoiceUnmatched>[];

  void sumar(Producto producto, int cantidad) {
    final existente = agregar.indexWhere((i) => i.producto.id == producto.id);
    if (existente >= 0) {
      agregar[existente].cantidad += cantidad;
    } else {
      agregar.add(VoiceCartItem(producto: producto, cantidad: cantidad));
    }
  }

  for (final (cantidad, query) in partesDictadas(texto)) {
    final cands = coincidenciasProducto(query, productos);
    if (cands.isEmpty) {
      noEncontrados.add(VoiceUnmatched(texto: query, cantidad: cantidad));
      continue;
    }
    final mejor = cands.first;
    final segunda = cands.length > 1 ? cands[1].puntaje : 0.0;

    final clara =
        mejor.razon == 'exacta' ||
        (mejor.razon == 'contiene' &&
            (cands.length == 1 || mejor.puntaje - segunda >= 0.2)) ||
        (cands.length == 1 && mejor.puntaje >= 0.6) ||
        (mejor.puntaje >= 0.8 && mejor.puntaje - segunda >= 0.2);

    if (clara) {
      sumar(mejor.producto, cantidad);
    } else {
      sugerencias.add(
        SugerenciaVoz(
          consulta: query,
          cantidad: cantidad,
          opciones: cands.map((c) => c.producto).toList(),
        ),
      );
    }
  }

  return ResolucionVoz(
    agregar: agregar,
    sugerencias: sugerencias,
    noEncontrados: noEncontrados,
  );
}

/// Datos de producto detectados en un dictado (todos opcionales).
class ProductDictation {
  ProductDictation({
    this.nombre,
    this.precio,
    this.cantidad,
    this.codigoBarras,
    this.categoria,
  });

  final String? nombre;
  final double? precio;
  final int? cantidad;
  final String? codigoBarras;
  final String? categoria;

  bool get vacio =>
      (nombre ?? '').isEmpty &&
      precio == null &&
      cantidad == null &&
      codigoBarras == null &&
      categoria == null;
}

/// Extrae los datos de un producto de una frase dictada.
///
/// Ej.: "coca cola precio veinte cantidad cinco" -> nombre "coca cola",
/// precio 20, cantidad 5. Los bloques que no se dicen quedan en `null`.
ProductDictation parseProductDictation(
  String texto, {
  List<String> categorias = const <String>[],
}) {
  var resto = ' ${normalizarVoz(texto)} ';

  String? codigo;
  double? precio;
  int? cantidad;
  String? categoria;

  // Código de barras: 8 a 14 dígitos.
  final codigoMatch = RegExp(r'\b\d{8,14}\b').firstMatch(resto);
  if (codigoMatch != null) {
    codigo = codigoMatch.group(0);
    resto = resto.replaceFirst(codigo!, ' ');
  }

  // Categoría: sólo si se dice explícitamente "categoría X".
  for (final cat in categorias) {
    final normalizada = normalizarVoz(cat);
    if (normalizada.isEmpty) continue;
    final marca = ' categoria $normalizada ';
    if (resto.contains(marca)) {
      categoria = cat;
      resto = resto.replaceFirst(marca, ' ');
      break;
    }
  }

  int? aNumero(String token) => numeroHablado(token);

  double? aDecimal(String token) {
    final numero = aNumero(token);
    if (numero != null) return numero.toDouble();
    return double.tryParse(token.replaceAll(',', '.'));
  }

  // Precio: "precio 20", "cuesta veinte", "20 pesos".
  final precioRegex = RegExp(
    r'(?:precio|cuesta|vale)\s+([a-z0-9]+)'
    r'|([a-z0-9]+)\s+(?:pesos|peso|rupias|dolares|dólares)',
  );
  final precioMatch = precioRegex.firstMatch(resto);
  if (precioMatch != null) {
    precio = aDecimal(precioMatch.group(1) ?? precioMatch.group(2) ?? '');
    resto = resto.replaceFirst(precioMatch.group(0)!, ' ');
  }

  // Cantidad: "cantidad 5", "5 piezas", "cinco unidades".
  final cantidadRegex = RegExp(
    r'(?:cantidad|son|lleva)\s+([a-z0-9]+)'
    r'|([a-z0-9]+)\s+(?:piezas?|pzas?|unidades?|u)\b',
  );
  final cantidadMatch = cantidadRegex.firstMatch(resto);
  if (cantidadMatch != null) {
    cantidad = aNumero(cantidadMatch.group(1) ?? cantidadMatch.group(2) ?? '');
    resto = resto.replaceFirst(cantidadMatch.group(0)!, ' ');
  }

  // Nombre: lo que sobra, sin palabras de relleno.
  const relleno = {
    'de',
    'del',
    'el',
    'la',
    'los',
    'las',
    'un',
    'una',
    'unos',
    'unas',
    'producto',
    'nuevo',
    'nueva',
    'con',
    'y',
    'para',
    'en',
    'por',
    'codigo',
    'categoria',
    'barra',
    'barras',
    'precio',
    'pesos',
    'piezas',
  };
  final nombre = resto
      .split(' ')
      .where((t) => t.isNotEmpty && !relleno.contains(t))
      .join(' ')
      .trim();

  return ProductDictation(
    nombre: nombre.isEmpty ? null : nombre,
    precio: precio,
    cantidad: cantidad,
    codigoBarras: codigo,
    categoria: categoria,
  );
}
