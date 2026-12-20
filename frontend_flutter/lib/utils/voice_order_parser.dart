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
        if (a == b ||
            (a.length >= 3 &&
                b.length >= 3 &&
                (a.startsWith(b) || b.startsWith(a)))) {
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

/// Quita una "s" final para comparar singular/plural ("huevos" -> "huevo").
String _raizToken(String token) {
  if (token.length > 3 && token.endsWith('s')) {
    return token.substring(0, token.length - 1);
  }
  return token;
}

/// Interpreta una frase dictada ("dos doritos y una coca") contra el catálogo.
VoiceParseResult parseVoiceOrder(String texto, List<Producto> productos) {
  // Se separa el texto ORIGINAL (normalizar quitaría las comas).
  final preparado = texto
      .toLowerCase()
      .replaceAll('media docena', '6')
      .replaceAll('docena', '12');

  // Separa varios productos: comas, "y", "más", "con", "and".
  final partes = preparado
      .split(
        RegExp(r',|\by\b|\bmas\b|\bmás\b|\bcon\b|\band\b|\bplus\b'),
      )
      .map(normalizarVoz)
      .where((parte) => parte.isNotEmpty);

  final items = <VoiceCartItem>[];
  final noEncontrados = <VoiceUnmatched>[];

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
    if (query.isEmpty) {
      continue;
    }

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
