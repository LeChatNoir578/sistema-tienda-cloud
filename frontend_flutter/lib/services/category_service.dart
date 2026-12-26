import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../utils/categorias.dart';
import 'api_service.dart';

/// Catálogo de categorías de la tienda actual, aislado por negocio.
///
/// Cada tienda nace sin categorías: el estado inicial es una lista vacía y
/// sólo se llena con la respuesta del backend o con categorías creadas por el
/// usuario. La caché local (`shared_preferences`) se aísla por tienda y se
/// borra por completo al cerrar sesión, crear un perfil nuevo o cambiar de
/// tienda/giro.
class CategoryService {
  CategoryService._();

  static final CategoryService instance = CategoryService._();

  // La caché se aísla por tienda para no mostrar categorías de otro negocio
  // que haya usado el mismo dispositivo.
  static const String prefijoCache = 'categorias_cache_';
  static const String _prefsKeyVieja = 'categorias_cache_v1';
  static String get _prefsKey =>
      '${prefijoCache}v2_${ApiConfig.storeId ?? 'anon'}';

  final ValueNotifier<List<String>> categorias = ValueNotifier<List<String>>(
    const <String>[],
  );

  /// Categorías con `id` (las creadas por la tienda se pueden eliminar).
  final ValueNotifier<List<CategoriaItem>> detalles =
      ValueNotifier<List<CategoriaItem>>(const <CategoriaItem>[]);

  bool _cargado = false;
  String? _claveCargada;
  int _generacion = 0;
  Future<void>? _limpiezaPendiente;

  void _resetMemoria() {
    _generacion++;
    _cargado = false;
    _claveCargada = null;
    categorias.value = const <String>[];
    detalles.value = const <CategoriaItem>[];
  }

  /// Borra el catálogo en memoria y todas las cachés de categorías del
  /// dispositivo (incluida la clave antigua global).
  Future<void> limpiarTodo() {
    _resetMemoria();
    final fut = _borrarPrefs();
    _limpiezaPendiente = fut;
    return fut.whenComplete(() {
      if (identical(_limpiezaPendiente, fut)) {
        _limpiezaPendiente = null;
      }
    });
  }

  /// Sólo limpia el estado en memoria (para transiciones de sesión).
  void limpiarMemoria() => _resetMemoria();

  Future<void> _borrarPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (key == _prefsKeyVieja || key.startsWith(prefijoCache)) {
          await prefs.remove(key);
        }
      }
    } catch (_) {
      // Nada que limpiar si el almacenamiento no está disponible.
    }
  }

  Future<void> _esperarLimpieza() async {
    while (_limpiezaPendiente != null) {
      final pendiente = _limpiezaPendiente!;
      await pendiente;
      if (identical(_limpiezaPendiente, pendiente)) {
        _limpiezaPendiente = null;
      }
    }
  }

  /// Carga la caché local de la tienda actual y luego intenta el backend.
  Future<void> ensureLoaded(ApiService api) async {
    final claveInicial = _prefsKey;
    if (_cargado && _claveCargada == claveInicial) {
      return;
    }
    await _esperarLimpieza();
    final clave = _prefsKey;
    if (_cargado && _claveCargada == clave) {
      return;
    }
    final gen = ++_generacion;
    _cargado = true;
    _claveCargada = clave;
    categorias.value = const <String>[];
    detalles.value = const <CategoriaItem>[];

    try {
      final prefs = await SharedPreferences.getInstance();
      if (gen != _generacion || clave != _prefsKey) {
        return;
      }
      // Limpia la caché global de versiones anteriores.
      await prefs.remove(_prefsKeyVieja);
      if (gen != _generacion || clave != _prefsKey) {
        return;
      }
      final raw = prefs.getString(clave);
      if (raw != null && raw.isNotEmpty) {
        final lista = (jsonDecode(raw) as List)
            .map((item) => item.toString())
            .where((item) => item.isNotEmpty)
            .toList();
        if (lista.isNotEmpty) {
          if (gen != _generacion || clave != _prefsKey) {
            return;
          }
          final ordenada = ordenarCategorias(lista);
          categorias.value = List<String>.unmodifiable(ordenada);
          // Sin ids hasta que responda el backend: no se muestran como
          // eliminables para no intentar borrar con un id inválido.
          detalles.value = List<CategoriaItem>.unmodifiable(
            ordenada.map((nombre) => CategoriaItem(id: '', nombre: nombre)),
          );
        }
      }
    } catch (_) {
      // Sin storage disponible: catálogo vacío hasta la respuesta del backend.
    }

    await _refrescar(api, gen, clave);
  }

  /// Vuelve a pedir el catálogo al backend (falla en silencio sin conexión).
  Future<void> refrescar(ApiService api) =>
      _refrescar(api, _generacion, _prefsKey);

  Future<void> _refrescar(ApiService api, int gen, String clave) async {
    try {
      final lista = await api.getCategoriasDetalladas();
      // Si cambió la tienda/sesión mientras llegaba la respuesta, se descarta.
      if (gen != _generacion || clave != _prefsKey) {
        return;
      }
      await _aplicarDetalles(lista);
    } catch (_) {
      // Se conserva la caché vigente.
    }
  }

  /// Crea la categoría en el backend y la agrega al catálogo local.
  Future<String> crear(ApiService api, String nombre) async {
    final gen = _generacion;
    final clave = _prefsKey;
    final creada = await api.crearCategoriaDetallada(nombre);
    if (gen == _generacion && clave == _prefsKey) {
      final existe = detalles.value.any(
        (item) => item.nombre.toLowerCase() == creada.nombre.toLowerCase(),
      );
      if (!existe) {
        await _aplicarDetalles([...detalles.value, creada]);
      }
    }
    return creada.nombre;
  }

  /// Elimina una categoría creada por la tienda y actualiza el catálogo local.
  ///
  /// El backend reasigna sus productos a `Sin categoría` en una sola operación.
  Future<CategoriaEliminada> eliminar(ApiService api, String id) async {
    final gen = _generacion;
    final clave = _prefsKey;
    final resultado = await api.eliminarCategoria(id);
    if (gen == _generacion && clave == _prefsKey) {
      final restantes = detalles.value.where((item) => item.id != id).toList();
      await _aplicarDetalles(restantes);
    }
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

  /// `true` si la categoría es base (ya no existen categorías base globales).
  bool esBase(String nombre) {
    return buscar(nombre)?.base ?? false;
  }

  Future<void> _aplicarDetalles(List<CategoriaItem> lista) async {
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
    await _actualizar(nombres);
  }

  Future<void> _actualizar(List<String> lista) async {
    final ordenada = ordenarCategorias(lista);
    categorias.value = List<String>.unmodifiable(ordenada);
    await _persistir(ordenada);
  }

  Future<void> _persistir(List<String> lista) async {
    final gen = _generacion;
    final clave = _prefsKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (gen != _generacion || clave != _prefsKey) {
        return;
      }
      await prefs.setString(clave, jsonEncode(lista));
    } catch (_) {
      // La caché en memoria sigue funcionando aunque falle la persistencia.
    }
  }
}
