import 'dart:math' as math;

import '../config/app_settings.dart';

/// Formatea un monto con la moneda configurada (ej. "$1,234.50" o "₲ 15,000").
String formatMoney(num value) {
  final negative = value < 0;
  final decimales = AppSettings.currencyDecimals;
  final fixed = value.abs().toStringAsFixed(decimales);
  final parts = fixed.split('.');
  final digits = parts[0];
  final buffer = StringBuffer();

  for (var i = 0; i < digits.length; i++) {
    final remaining = digits.length - i;
    buffer.write(digits[i]);
    if (remaining > 1 && remaining % 3 == 1) {
      buffer.write(',');
    }
  }

  final simbolo = AppSettings.currencySymbol;
  final espacio = simbolo.length > 1 && !simbolo.endsWith(' ') ? ' ' : '';
  final fraccion = decimales > 0 ? '.${parts[1]}' : '';
  return '${negative ? '-' : ''}$simbolo$espacio${buffer.toString()}$fraccion';
}

/// Fecha corta local: 01/12/2026 14:35.
String formatDate(DateTime? date) {
  if (date == null) {
    return '';
  }
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.day)}/${two(local.month)}/${local.year} '
      '${two(local.hour)}:${two(local.minute)}';
}

/// Convierte "12,50" o "12.50" a double sin lanzar excepciones.
double? parseDecimal(String raw) {
  final cleaned = raw.trim().replaceAll(',', '.');
  if (cleaned.isEmpty) {
    return null;
  }
  return double.tryParse(cleaned);
}

/// Interpreta especificaciones libres como mapa clave-valor o texto plano.
///
/// Si todas las líneas tienen formato "Clave: Valor" se devuelve un mapa;
/// en caso contrario se devuelve el texto unido con separadores.
dynamic parseEspecificaciones(String raw) {
  final lines = raw
      .split(RegExp(r'[\n;]'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  if (lines.isEmpty) {
    return null;
  }

  final map = <String, String>{};
  var allPairs = true;
  for (final line in lines) {
    final index = line.indexOf(':');
    if (index <= 0 || index == line.length - 1) {
      allPairs = false;
      break;
    }
    final key = line.substring(0, index).trim();
    final value = line.substring(index + 1).trim();
    if (key.isEmpty || value.isEmpty) {
      allPairs = false;
      break;
    }
    map[key] = value;
  }

  if (allPairs && map.isNotEmpty) {
    return map;
  }
  return lines.join(' · ');
}

/// Porcentaje de stock para la barra visual (0.0 a 1.0).
double stockRatio(int cantidad) {
  if (cantidad <= 0) {
    return 0;
  }
  return math.min(cantidad / 30.0, 1.0);
}
