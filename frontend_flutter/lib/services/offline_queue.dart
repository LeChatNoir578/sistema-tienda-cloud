import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import 'api_service.dart';

/// Cola de operaciones pendientes cuando no hay conexión.
///
/// Cada operación lleva un `client_tx_id` único generado en el teléfono, así
/// que reenviarla nunca duplica el movimiento en Atlas. Se persiste en
/// `shared_preferences` y se sube sola con `POST /sync/batch`.
class OfflineQueue {
  OfflineQueue._();

  static final OfflineQueue instance = OfflineQueue._();

  /// Clave antigua (genérica). Solo se migra una vez.
  static const String _prefsKeyVieja = 'offline_queue_v1';

  String? _claveActual;

  /// Clave por tienda Y modo: evita mezclar colas entre negocios.
  String get _clave =>
      'offline_queue_${ApiConfig.storeId ?? 'anon'}_${ApiConfig.businessMode}';

  /// Operaciones pendientes de subir (para la insignia de la interfaz).
  final ValueNotifier<int> pendientes = ValueNotifier<int>(0);

  /// `true` mientras se está sincronizando.
  final ValueNotifier<bool> sincronizando = ValueNotifier<bool>(false);

  final List<Map<String, dynamic>> _ops = <Map<String, dynamic>>[];
  final Random _random = Random();

  bool _cargado = false;

  /// Bandera explícita para no lanzar `sync()` concurrentes.
  bool _isSyncing = false;

  List<Map<String, dynamic>> get operaciones =>
      List<Map<String, dynamic>>.unmodifiable(_ops);

  /// Carga la cola guardada y intenta subirla (idempotente).
  Future<void> init(ApiService api) async {
    final clave = _clave;
    if (_cargado && _claveActual == clave) {
      return;
    }
    _cargado = true;
    _claveActual = clave;
    _ops.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      // Migración única: la cola genérica pasa a la tienda/modo actual.
      final vieja = prefs.getString(_prefsKeyVieja);
      if (vieja != null && vieja.isNotEmpty && prefs.getString(clave) == null) {
        await prefs.setString(clave, vieja);
        await prefs.remove(_prefsKeyVieja);
      }
      final raw = prefs.getString(clave);
      if (raw != null && raw.isNotEmpty) {
        for (final item in jsonDecode(raw) as List) {
          if (item is Map) {
            _ops.add(Map<String, dynamic>.from(item));
          }
        }
      }
    } catch (_) {
      // Sin storage se trabaja solo en memoria.
    }
    _actualizar();
    unawaited(sync(api));
  }

  /// UUID-ish local único para la operación.
  String nuevoTxId() {
    final ahora = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final azar = _random.nextInt(0x7fffffff).toRadixString(36);
    return '$ahora-$azar';
  }

  /// Guarda una operación para enviarla cuando haya conexión.
  Future<String> enqueue(String type, Map<String, dynamic> payload) async {
    final txId = nuevoTxId();
    _ops.add({
      'client_tx_id': txId,
      'id_local': txId,
      'type': type,
      'payload': payload,
    });
    _actualizar();
    await _persistir();
    return txId;
  }

  /// Sube las pendientes en lotes de 20 y elimina las confirmadas.
  ///
  /// Devuelve cuántas quedan pendientes.
  Future<int> sync(ApiService api) async {
    if (_ops.isEmpty || _isSyncing) {
      return _ops.length;
    }
    _isSyncing = true;
    sincronizando.value = true;
    try {
      final copia = _ops
          .map(
            (op) => {
              'client_tx_id': op['client_tx_id'],
              'id_local': op['id_local'] ?? op['client_tx_id'],
              'type': op['type'],
              'payload': op['payload'],
            },
          )
          .toList();

      final resueltos = <String>{};
      for (var i = 0; i < copia.length; i += 20) {
        final lote = copia.sublist(i, min(i + 20, copia.length));
        final data = await api.sincronizarLote(lote);
        for (final item in (data['results'] as List? ?? const [])) {
          if (item is Map &&
              (item['status'] == 'ok' || item['status'] == 'duplicate')) {
            resueltos.add(item['client_tx_id'].toString());
          }
        }
      }

      if (resueltos.isNotEmpty) {
        _ops.removeWhere((op) => resueltos.contains(op['client_tx_id']));
        _actualizar();
        await _persistir();
      }
    } on ApiException {
      // Sin conexión: se reintenta en el siguiente ciclo.
    } catch (_) {
      // Cualquier fallo deja la cola intacta.
    } finally {
      _isSyncing = false;
      sincronizando.value = false;
    }
    return _ops.length;
  }

  void _actualizar() => pendientes.value = _ops.length;

  Future<void> _persistir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_claveActual ?? _clave, jsonEncode(_ops));
    } catch (_) {
      // La cola en memoria sigue funcionando.
    }
  }

  /// Olvida la cola en memoria (al cerrar sesión). La copia guardada por
  /// tienda/modo se conserva para cuando ese negocio vuelva a entrar.
  Future<void> limpiarMemoria() async {
    _ops.clear();
    _claveActual = null;
    _cargado = false;
    _actualizar();
  }

  /// Vacía la cola (pruebas o cierre de sesión).
  @visibleForTesting
  Future<void> limpiar() async {
    _ops.clear();
    _actualizar();
    await _persistir();
  }
}
