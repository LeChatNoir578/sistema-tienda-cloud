import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../utils/categorias.dart';
import 'api_service.dart';

/// Catálogo global de categorías con caché local ligera.
///
/// Se carga una vez al iniciar la app (memoria + `shared_preferences`), se
/// refresca al consultar el backend y se actualiza al crear una categoría.
/// Las pantallas escuchan [categorias] para no pedirla en cada apertura.
class CategoryService {
  CategoryService._();

  static final CategoryService instance = CategoryService._();

  // La caché se aísla por tienda para no mostrar categorías de otro negocio
  // que haya usado el mismo dispositivo.
  static const String _prefsPrefix = 'categorias_cache_v2_';
  static const String _prefsKeyVieja = 'categorias_cache_v1';
  static String get _prefsKey =>
      '$_prefsPrefix${ApiConfig.storeId ?? 'anon'}';

  final ValueNotifier<List<String>> categorias = ValueNotifier<List<String>>(
    kCategoriasTienda,
  );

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
          categorias.value = List<String>.unmodifiable(
            ordenarCategorias(lista),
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
      final lista = await api.getCategorias();
      if (lista.isNotEmpty) {
        _actualizar(lista);
      }
    } catch (_) {
      // Se conserva la caché vigente.
    }
  }

  /// Crea la categoría en el backend y la agrega al catálogo local.
  Future<String> crear(ApiService api, String nombre) async {
    final creada = await api.crearCategoria(nombre);
    final lista = [...categorias.value];
    if (!lista.any((item) => item.toLowerCase() == creada.toLowerCase())) {
      lista.add(creada);
    }
    _actualizar(lista);
    return creada;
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
