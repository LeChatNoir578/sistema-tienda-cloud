import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../utils/categorias.dart';
import 'api_service.dart';

/// Catálogo global de categorías con caché local ligera.
///
/// Se carga una vez al iniciar la app (memoria + `shared_preferences`), se
/// refresca al consultar el backend y se actualiza al crear/eliminar una
/// categoría. Las pantallas escuchan [categorias] o [detalles] para no pedirla
/// en cada apertura.
class CategoryService {
  CategoryService._();

  static final CategoryService instance = CategoryService._();

  // La caché se aísla por tienda para no mostrar categorías de otro negocio
  // que haya usado el mismo dispositivo.
  static const String _prefsPrefix = 'categorias_cache_v2_';
  static const String _prefsKeyVieja = 'categorias_cache_v1';
  static String get _prefsKey =>
      '$_prefsPrefix${ApiConfig.storeId ?? 'anon'}';

  static final List<CategoriaItem> _fallback = List<CategoriaItem>.unmodifiable(
    ordenarCategorias(kCategoriasTienda).map(
      (nombre) => CategoriaItem(id: '', nombre: nombre, base: true),
    ),
  );

  final ValueNotifier<List<String>> categorias = ValueNotifier<List<String>>(
    kCategoriasTienda,
  );

  /// Categorías con `id` y bandera `base` (las personalizadas se pueden
  /// eliminar desde el selector).
  final ValueNotifier<List<CategoriaItem>> detalles =
      ValueNotifier<List<CategoriaItem>>(_fallback);

  bool _cargado = false;
  String? _claveCargada;

  /// Carga la caché local de la tienda actual y luego intenta el backend.
  Future<void> ensureLoaded(ApiService api) async {
    final clave = _prefsKey;
    if (_cargado && _claveCargada == clave) {
      return;
    }
    _cargado = true;
    _claveCargada = clave;
    categorias.value = kCategoriasTienda;
    detalles.value = _fallback;

    try {
      final prefs = await SharedPreferences.getInstance();
      // Limpia la caché global de versiones anteriores.
      await prefs.remove(_prefsKeyVieja);
      final raw = prefs.getString(clave);
      if (raw != null && raw.isNotEmpty) {
        final lista = (jsonDecode(raw) as List)
            .map((item) => item.toString())
            .where((item) => item.isNotEmpty)
            .toList();
        if (lista.isNotEmpty) {
          final ordenada = ordenarCategorias(lista);
          categorias.value = List<String>.unmodifiable(ordenada);
          // Sin ids hasta que responda el backend: no se muestran como
          // eliminables para no intentar borrar con un id inválido.
          detalles.value = List<CategoriaItem>.unmodifiable(
            ordenada.map(
              (nombre) => CategoriaItem(id: '', nombre: nombre, base: true),
            ),
          );
        }
      }
    } catch (_) {
      // Sin storage disponible se usa la lista base en memoria.
    }

    await refrescar(api);
  }

  /// Vuelve a pedir el catálogo al backend (falla en silencio sin conexión).
  Future<void> refrescar(ApiService api) async {
    try {
      final lista = await api.getCategoriasDetalladas();
      if (lista.isNotEmpty) {
        _aplicarDetalles(lista);
      }
    } catch (_) {
      // Se conserva la caché vigente.
    }
  }

  /// Crea la categoría en el backend y la agrega al catálogo local.
  Future<String> crear(ApiService api, String nombre) async {
    final creada = await api.crearCategoriaDetallada(nombre);
    final existe = detalles.value.any(
      (item) => item.nombre.toLowerCase() == creada.nombre.toLowerCase(),
    );
    if (!existe) {
      _aplicarDetalles([...detalles.value, creada]);
    }
    return creada.nombre;
  }

  /// Elimina una categoría creada por la tienda y actualiza el catálogo local.
  ///
  /// El backend reasigna sus productos a `Sin categoría` en una sola operación.
  Future<CategoriaEliminada> eliminar(ApiService api, String id) async {
    final resultado = await api.eliminarCategoria(id);
    final restantes = detalles.value.where((item) => item.id != id).toList();
    _aplicarDetalles(restantes);
    return resultado;
  }

  /// Busca una categoría del catálogo por nombre (sin distinguir mayúsculas).
  CategoriaItem? buscar(String nombre) {
    final clave = nombre.trim().toLowerCase();
    for (final item in detalles.value) {
      if (item.nombre.toLowerCase() == clave) {
        return item;
      }
    }
    return null;
  }

  /// `true` si la categoría es base (no se puede eliminar).
  bool esBase(String nombre) {
    return buscar(nombre)?.base ?? false;
  }

  void _aplicarDetalles(List<CategoriaItem> lista) {
    final unicos = <String, CategoriaItem>{};
    for (final item in lista) {
      final clave = item.nombre.toLowerCase();
      if (clave.isEmpty) continue;
      unicos.putIfAbsent(clave, () => item);
    }
    final nombres = ordenarCategorias(unicos.values.map((item) => item.nombre));
    detalles.value = List<CategoriaItem>.unmodifiable(
      nombres.map((nombre) => unicos[nombre.toLowerCase()]!),
    );
    _actualizar(nombres);
  }

  void _actualizar(List<String> lista) {
    final ordenada = ordenarCategorias(lista);
    categorias.value = List<String>.unmodifiable(ordenada);
    _persistir(ordenada);
  }

  Future<void> _persistir(List<String> lista) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(lista));
    } catch (_) {
      // La caché en memoria sigue funcionando aunque falle la persistencia.
    }
  }
}
