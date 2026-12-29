import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../models/producto.dart';
import '../models/proveedor.dart';
import 'productos_cache.dart';

/// Copia local del catálogo de productos, la lista de proveedores y las
/// ventas del día, para poder entrar sin conexión.
///
/// El catálogo también vive en [ProductosCache]; aquí se guarda una copia
/// única bajo una clave compartida.
class OfflineSnapshot {
  OfflineSnapshot._();

  static const String _clave = 'offline_snapshot_v1';

  static List<Producto> _productosPorDefecto() {
    final lista = ProductosCache.memoria(
      storeId: ApiConfig.storeId ?? 'anon',
      businessMode: ApiConfig.businessMode,
    );
    return lista ?? const <Producto>[];
  }

  static Future<void> guardar({
    List<Producto>? productos,
    List<Proveedor>? proveedores,
    List<dynamic>? ventasDelDia,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final data = <String, dynamic>{
        'productos': (productos ?? _productosPorDefecto())
            .map((p) => p.toJson())
            .toList(),
        'proveedores': (proveedores ?? const <Proveedor>[])
            .map((p) => p.toJson())
            .toList(),
        'ventas_del_dia': (ventasDelDia ?? const <dynamic>[]),
      };
      await prefs.setString(_clave, jsonEncode(data));
    } catch (_) {
      // Sin storage la copia en memoria sigue funcionando.
    }
  }

  /// Lee la copia guardada (si existe).
  static Future<Map<String, dynamic>?> cargar() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_clave);
      if (raw == null || raw.isEmpty) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      return data;
    } catch (_) {
      return null;
    }
  }
}
