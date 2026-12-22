import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/anaquel.dart';

/// Caché offline de anaqueles de ferretería aislada por tienda y giro.
///
/// La clave siempre es `cached_hardware_shelves_<storeId>_<businessMode>`
/// para no mezclar secciones entre negocios ni entre módulos. La memoria se
/// limpia al cerrar sesión, cambiar de cuenta o cambiar de giro.
class AnaquelesCache {
  AnaquelesCache._();

  static const String prefijo = 'cached_hardware_shelves_';

  static final Map<String, List<Anaquel>> _memoria = <String, List<Anaquel>>{};

  static String clave({
    required String storeId,
    required String businessMode,
  }) => '$prefijo${storeId}_$businessMode';

  static List<Anaquel>? memoria({
    required String storeId,
    required String businessMode,
  }) {
    final key = clave(storeId: storeId, businessMode: businessMode);
    final lista = _memoria[key];
    return lista == null ? null : List<Anaquel>.unmodifiable(lista);
  }

  /// Devuelve los anaqueles guardados para la tienda y giro dados.
  static Future<List<Anaquel>?> leer({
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
          .map((item) => Anaquel.fromJson(Map<String, dynamic>.from(item)))
          .where((a) => a.id.isNotEmpty && a.nombre.isNotEmpty)
          .toList();
      _memoria[key] = lista;
      return List<Anaquel>.unmodifiable(lista);
    } catch (_) {
      return null;
    }
  }

  /// Guarda la lista bajo la clave de la tienda y giro actuales.
  static Future<void> guardar({
    required String storeId,
    required String businessMode,
    required List<Anaquel> anaqueles,
  }) async {
    final key = clave(storeId: storeId, businessMode: businessMode);
    final copia = List<Anaquel>.from(anaqueles);
    _memoria[key] = copia;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode(copia.map((a) => a.toJson()).toList()),
      );
    } catch (_) {
      // La caché es opcional; no bloquea la pantalla.
    }
  }

  static void limpiarMemoria() {
    _memoria.clear();
  }

  /// Borra la memoria y todas las cachés de anaqueles del dispositivo.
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
