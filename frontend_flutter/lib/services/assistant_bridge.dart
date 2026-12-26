import 'package:flutter/foundation.dart';

import '../models/producto.dart';
import '../models/cuenta.dart';
import 'api_service.dart';

/// Contexto que una pantalla presta al asistente flotante.
class AssistantContexto {
  const AssistantContexto({
    required this.cuenta,
    required this.catalogo,
    required this.api,
    required this.refrescar,
    this.buscar,
    this.abrirCobro,
    this.ejecutarComida,
    this.ejecutarGanado,
    this.ejecutarHardware,
    this.modo = 'tienda',
  });

  final Cuenta cuenta;
  final List<Producto> Function() catalogo;
  final ApiService api;
  final void Function() refrescar;
  final void Function(String)? buscar;
  final void Function()? abrirCobro;
  final String modo;

  /// En Modo Comida: ejecuta el comando y devuelve la respuesta breve.
  final Future<String> Function(String texto)? ejecutarComida;

  /// En Modo Ganado: ejecuta el comando y devuelve la respuesta breve.
  final Future<String> Function(String texto)? ejecutarGanado;

  /// En Modo Ferretería: ejecuta el comando y devuelve la respuesta breve.
  final Future<String> Function(String texto)? ejecutarHardware;
}

/// Puente global entre la burbuja flotante y la pantalla activa.
///
/// Se registra por capas (Dashboard, Cobro...) y la última es la que manda.
class AssistantBridge extends ChangeNotifier {
  AssistantBridge._();

  static final AssistantBridge instance = AssistantBridge._();

  final List<MapEntry<Object, AssistantContexto>> _registros = [];
  final Set<Object> _burbujaOculta = <Object>{};

  void registrar(Object token, AssistantContexto contexto) {
    _registros.removeWhere((entrada) => entrada.key == token);
    _registros.add(MapEntry(token, contexto));
    notifyListeners();
  }

  void desregistrar(Object token) {
    final teniaContexto = _registros.any((entrada) => entrada.key == token);
    _registros.removeWhere((entrada) => entrada.key == token);
    final teniaOcultamiento = _burbujaOculta.remove(token);
    if (teniaContexto || teniaOcultamiento) {
      notifyListeners();
    }
  }

  /// `true` mientras alguna vista (p. ej. la calculadora manual) pidió ocultar
  /// la burbuja flotante para no tapar sus controles.
  bool get burbujaOculta => _burbujaOculta.isNotEmpty;

  /// Oculta o restaura la burbuja flotante; cada token se libera en su dispose.
  void ocultarBurbuja(Object token, bool ocultar) {
    final cambio = ocultar
        ? _burbujaOculta.add(token)
        : _burbujaOculta.remove(token);
    if (cambio) {
      notifyListeners();
    }
  }

  AssistantContexto? get actual =>
      _registros.isEmpty ? null : _registros.last.value;

  List<AssistantContexto> get todos =>
      _registros.map((entrada) => entrada.value).toList();
}
