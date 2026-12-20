// Utilidades para lectura de códigos de barras comerciales.

import '../models/producto.dart';
//
// - Limpia espacios en blanco y caracteres de separación.
// - Valida el dígito verificador de EAN-13, EAN-8, UPC-A y UPC-E.
// - Normaliza ceros iniciales entre UPC-A (12 dígitos) y EAN-13 (13 dígitos
//   con `0` al inicio) para encontrar un producto con 12 o 13 dígitos.

final RegExp _digits = RegExp(r'^\d+$');

/// Nombres de los fórmatos comerciales de tienda.
const List<String> kStoreBarcodeFormatNames = <String>[
  'ean13',
  'ean8',
  'upcA',
  'upcE',
  'code128',
  'code39',
];

/// Elimina espacios, guiones y saltos de línea que puedan venir del lector.
String cleanBarcode(String raw) {
  return raw.trim().replaceAll(RegExp(r'\s+'), '');
}

bool _esNumerico(String s) => s.isNotEmpty && _digits.hasMatch(s);

/// `true` si el código tiene dígito verificador válido (EAN/UPC).
bool hasValidChecksum(String raw) {
  final s = cleanBarcode(raw);
  if (!_esNumerico(s)) {
    return false;
  }
  switch (s.length) {
    case 8:
      // UPC-E tiene 8 dígitos incluyendo verificador; EAN-8 también.
      return _upcE(s) || _ean8(s);
    case 12:
      return _upcA(s);
    case 13:
      return _ean13(s);
    default:
      return false;
  }
}

/// Variantes a probar al buscar en la base de datos (incluye normalización
/// de ceros iniciales y equivalencia UPC-A/EAN-13).
List<String> barcodeVariants(String raw) {
  final s = cleanBarcode(raw);
  if (s.isEmpty) {
    return const <String>[];
  }
  final out = <String>[s];
  void add(String v) {
    if (v.isNotEmpty && !out.contains(v)) {
      out.add(v);
    }
  }

  if (_esNumerico(s)) {
    final sinCeros = s.replaceFirst(RegExp(r'^0+'), '');
    final base = sinCeros.isEmpty ? '0' : sinCeros;
    add(base);
    // UPC-A (12) <-> EAN-13 (13 con 0 al inicio).
    if (s.length == 12) {
      add('0$s');
    }
    if (s.length == 13 && s.startsWith('0')) {
      add(s.substring(1));
    }
    if (base.length == 12) {
      add('0$base');
    }
    if (base.length == 13 && base.startsWith('0')) {
      add(base.substring(1));
    }
    // Re-aplicar ceros iniciales a UPC-A (12 dígitos).
    if (s.length < 12 && base != '0') {
      final padded = base.padLeft(12, '0');
      add(padded);
      add('0$padded');
    }
  }
  return out;
}

int _checkDigit(List<int> digits, List<int> pesos) {
  var suma = 0;
  for (var i = 0; i < digits.length; i++) {
    suma += digits[i] * pesos[i];
  }
  return (10 - (suma % 10)) % 10;
}

List<int> _ints(String s) => s.split('').map(int.parse).toList();

bool _ean13(String s) {
  if (s.length != 13) {
    return false;
  }
  final d = _ints(s);
  final check = d.removeLast();
  final pesos = <int>[for (var i = 0; i < 12; i++) i.isEven ? 1 : 3];
  return _checkDigit(d, pesos) == check;
}

bool _ean8(String s) {
  if (s.length != 8) {
    return false;
  }
  final d = _ints(s);
  final check = d.removeLast();
  // EAN-8: pesos 3,1,3,1,3,1,3
  final pesos = <int>[for (var i = 0; i < 7; i++) i.isEven ? 3 : 1];
  return _checkDigit(d, pesos) == check;
}

bool _upcA(String s) {
  if (s.length != 12) {
    return false;
  }
  // UPC-A == EAN-13 con `0` al inicio.
  return _ean13('0$s');
}

bool _upcE(String s) {
  if (s.length != 8) {
    return false;
  }
  final expandido = _upcEaUpcA(s);
  return expandido != null && _upcA(expandido);
}

/// Expande UPC-E (8 dígitos) a UPC-A (12 dígitos). `null` si no aplica.
String? _upcEaUpcA(String s) {
  if (!_esNumerico(s) || s.length != 8) {
    return null;
  }
  final ns = s[0]; // número de sistema
  final check = s[7];
  final body = s.substring(1, 7); // D1..D6
  final d6 = body[5];
  String upcA;
  if (d6 == '0' || d6 == '1' || d6 == '2') {
    upcA =
        '$ns${body.substring(0, 2)}$d6'
        '0000'
        '${body.substring(2, 5)}$check';
  } else if (d6 == '3') {
    upcA = '$ns${body.substring(0, 3)}00000${body.substring(3, 5)}$check';
  } else if (d6 == '4') {
    upcA = '$ns${body.substring(0, 4)}00000${body.substring(4, 5)}$check';
  } else {
    upcA = '$ns${body.substring(0, 5)}0000$d6$check';
  }
  return upcA.length == 12 ? upcA : null;
}

/// Busca un producto en el catálogo local por código de barras.
///
/// Compara todas las variantes normalizadas (UPC-A/EAN-13, ceros iniciales,
/// espacios) de lo escaneado contra las de cada producto guardado.
Producto? searchLocalCatalog(List<Producto> productos, String codigo) {
  final escaneadas = barcodeVariants(
    codigo,
  ).map((v) => v.toLowerCase()).toSet();
  if (escaneadas.isEmpty) {
    return null;
  }
  for (final producto in productos) {
    final guardado = cleanBarcode(producto.codigoBarras ?? '');
    if (guardado.isEmpty) {
      continue;
    }
    final propias = barcodeVariants(
      guardado,
    ).map((v) => v.toLowerCase()).toSet();
    if (escaneadas.intersection(propias).isNotEmpty) {
      return producto;
    }
  }
  return null;
}
