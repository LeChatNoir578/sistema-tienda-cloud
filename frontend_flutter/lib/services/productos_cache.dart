import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/producto.dart';

/// Caché local del catálogo de productos para despacho instantáneo.
///
/// Vive en memoria y se persiste en `shared_preferences` con una clave aislada
/// por tienda, giro y módulo (`cached_productos_<store>_<mode>_<modulo>`).
/// Se limpia al cerrar sesión, cambiar de tienda o cambiar de giro desde
/// [ApiConfig.limpiarCachesDeContexto], de modo que nunca se mezclan catálogos.
class ProductosCache {
  ProductosCache._();

  static const String prefijo = 'cached_productos_';

  /// Tope de productos guardados para no inflar `shared_preferences` ni la RAM.
  static const int maximoProductos = 500;

  static final Map<String, List<Producto>> _memoria =
      <String, List<Producto>>{};
  static final Map<String, String> _memoriaRaw = <String, String>{};

  static String clave({
    required String storeId,
    required String businessMode,
    String modulo = 'retail',
  }) => '$prefijo${storeId}_${businessMode}_$modulo';

  static List<Producto>? memoria({
    required String storeId,
    required String businessMode,
    String modulo = 'retail',
  }) {
    final key = clave(
      storeId: storeId,
      businessMode: businessMode,
      modulo: modulo,
    );
    final lista = _memoria[key];
    return lista == null ? null : List<Producto>.unmodifiable(lista);
  }

  /// Lee el catálogo desde memoria o disco sin red.
  ///
  /// Si el texto persistido no cambió, reutiliza la lista decodificada en
  /// memoria (sin `jsonDecode`); si el almacenamiento fue limpiado o cambio de
  /// tienda, descarta la copia en memoria para no servir datos de otro perfil.
  static Future<List<Producto>?> leer({
    required String storeId,
    required String businessMode,
    String modulo = 'retail',
  }) async {
    final key = clave(
      storeId: storeId,
      businessMode: businessMode,
      modulo: modulo,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) {
        _memoria.remove(key);
        _memoriaRaw.remove(key);
        return null;
      }
      final enMemoria = _memoria[key];
      if (enMemoria != null && raw == _memoriaRaw[key]) {
        return List<Producto>.unmodifiable(enMemoria);
      }
      final data = jsonDecode(raw);
      if (data is! List) return null;
      final lista = data
          .whereType<Map>()
          .map((item) => Producto.fromJson(Map<String, dynamic>.from(item)))
          .where((producto) => producto.id.isNotEmpty)
          .toList();
      _memoria[key] = lista;
      _memoriaRaw[key] = raw;
      return List<Producto>.unmodifiable(lista);
    } catch (_) {
      final enMemoria = _memoria[key];
      return enMemoria == null ? null : List<Producto>.unmodifiable(enMemoria);
    }
  }

  /// Guarda el catálogo en memoria y en disco sin bloquear la UI.
  static Future<void> guardar({
    required String storeId,
    required String businessMode,
    required List<Producto> productos,
    String modulo = 'retail',
  }) async {
    final key = clave(
      storeId: storeId,
      businessMode: businessMode,
      modulo: modulo,
    );
    final copia = productos.take(maximoProductos).toList();
    final encoded = jsonEncode(
      copia.map((producto) => producto.toJson()).toList(),
    );
    _memoria[key] = copia;
    _memoriaRaw[key] = encoded;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, encoded);
    } catch (_) {
      // La caché en memoria sigue disponible aunque falle el almacenamiento.
    }
  }

  /// Actualiza un producto dentro de la caché (sin reescribir todo el catálogo
  /// en memoria) y persiste el cambio.
  static Future<void> actualizarProducto({
    required String storeId,
    required String businessMode,
    required Producto producto,
    String modulo = 'retail',
  }) async {
    final key = clave(
      storeId: storeId,
      businessMode: businessMode,
      modulo: modulo,
    );
    final lista = _memoria[key];
    if (lista == null) return;
    final index = lista.indexWhere((item) => item.id == producto.id);
    if (index >= 0) {
      lista[index] = producto;
    } else {
      lista.insert(0, producto);
    }
    await guardar(
      storeId: storeId,
      businessMode: businessMode,
      productos: lista,
      modulo: modulo,
    );
  }

  /// Quita un producto de la caché tras eliminarlo en el backend.
  static Future<void> eliminarProducto({
    required String storeId,
    required String businessMode,
    required String productoId,
    String modulo = 'retail',
  }) async {
    final key = clave(
      storeId: storeId,
      businessMode: businessMode,
      modulo: modulo,
    );
    final lista = _memoria[key];
    if (lista == null) return;
    lista.removeWhere((item) => item.id == productoId);
    await guardar(
      storeId: storeId,
      businessMode: businessMode,
      productos: lista,
      modulo: modulo,
    );
  }

  static void limpiarMemoria() {
    _memoria.clear();
    _memoriaRaw.clear();
  }

  /// Borra la memoria y todas las cachés de catálogo del dispositivo.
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
