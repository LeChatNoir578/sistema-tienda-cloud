import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/empleado.dart';

/// Caché offline de empleados aislada por tienda y giro.
///
/// La clave siempre es `cached_employees_<storeId>_<businessMode>` para que
/// no se mezclen empleados entre negocios ni entre módulos. La memoria se
/// limpia al cerrar sesión o cambiar de cuenta/giro.
class EmpleadosCache {
  EmpleadosCache._();

  static const String prefijo = 'cached_employees_';

  static List<Empleado>? _memoria;
  static String? _memoriaClave;

  static String clave({
    required String storeId,
    required String businessMode,
  }) => '$prefijo${storeId}_$businessMode';

  static List<Empleado>? memoria({
    required String storeId,
    required String businessMode,
  }) {
    final key = clave(storeId: storeId, businessMode: businessMode);
    if (_memoriaClave != key || _memoria == null) return null;
    return List<Empleado>.unmodifiable(_memoria!);
  }

  /// Devuelve la lista guardada para la tienda y giro dados, si existe.
  static Future<List<Empleado>?> leer({
    required String storeId,
    required String businessMode,
  }) async {
    final key = clave(storeId: storeId, businessMode: businessMode);
    final enMemoria = memoria(storeId: storeId, businessMode: businessMode);
    if (enMemoria != null) return enMemoria;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      final data = jsonDecode(raw);
      if (data is! List) return null;
      final lista = data
          .whereType<Map>()
          .map((item) => Empleado.fromJson(Map<String, dynamic>.from(item)))
          .where((e) => e.id.isNotEmpty)
          .toList();
      _memoria = lista;
      _memoriaClave = key;
      return List<Empleado>.unmodifiable(lista);
    } catch (_) {
      return null;
    }
  }

  /// Guarda la lista bajo la clave de la tienda y giro actuales.
  static Future<void> guardar({
    required String storeId,
    required String businessMode,
    required List<Empleado> empleados,
  }) async {
    final key = clave(storeId: storeId, businessMode: businessMode);
    final copia = List<Empleado>.from(empleados);
    _memoria = copia;
    _memoriaClave = key;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode(copia.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // La caché es opcional; no bloquea la pantalla.
    }
  }

  static void limpiarMemoria() {
    _memoria = null;
    _memoriaClave = null;
  }

  /// Borra la lista en memoria y todas las cachés de empleados del dispositivo.
  static Future<void> limpiarTodo() async {
    limpiarMemoria();
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith(prefijo)) {
          await prefs.remove(key);
        }
      }
    } catch (_) {
      // Nada que limpiar si el almacenamiento no está disponible.
    }
  }
}
