import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../models/admin.dart';
import '../models/anaquel.dart';
import '../models/asistente.dart';
import '../models/comida.dart';
import '../models/cotizacion.dart';
import '../models/deudor.dart';
import '../models/ganado.dart';
import '../models/empleado.dart';
import '../models/extra.dart';
import '../models/nota_proveedor.dart';
import '../models/producto.dart';
import '../models/proveedor.dart';
import '../models/turno.dart';
import '../utils/barcode.dart';
import '../models/reporte.dart';
import 'subscription_events.dart';

/// Error controlado de la API con código HTTP y mensaje legible.
class ApiException implements Exception {
  ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  bool get esNoAutorizado => statusCode == 401;

  @override
  String toString() => message;
}

class LoginResult {
  const LoginResult({
    required this.accessToken,
    required this.tokenType,
    required this.tienda,
    this.tiendaId,
    this.role,
    this.storeId,
    this.employeeName,
    this.businessMode,
    this.subscriptionStatus,
    this.freeItemLimit = 10,
    this.subscriptionExpiresAt,
    this.subscriptionRecordCount = 0,
    this.language,
    this.currencyCode,
    this.currencySymbol,
    this.countryPhoneCode,
    this.timezone,
    this.country,
  });

  final String accessToken;
  final String tokenType;
  final String tienda;
  final String? tiendaId;
  final String? role;
  final String? storeId;
  final String? employeeName;
  final String? businessMode;
  final String? subscriptionStatus;
  final int freeItemLimit;
  final DateTime? subscriptionExpiresAt;
  final int subscriptionRecordCount;
  final String? language;
  final String? currencyCode;
  final String? currencySymbol;
  final String? countryPhoneCode;
  final String? timezone;
  final String? country;
}

/// Cliente HTTP de la API del Sistema de Tienda Cloud.
/// Categoría del catálogo con su identificador para poder eliminarla.
class CategoriaItem {
  const CategoriaItem({
    required this.id,
    required this.nombre,
    this.base = false,
  });

  final String id;
  final String nombre;
  final bool base;

  bool get esPersonalizada => id.isNotEmpty && !base;

  factory CategoriaItem.fromJson(Map<String, dynamic> json) {
    return CategoriaItem(
      id: (json['id'] ?? '').toString(),
      nombre: (json['nombre'] ?? '').toString().trim(),
      base: json['base'] == true,
    );
  }
}

/// Resultado de eliminar una categoría (incluye productos reasignados).
class CategoriaEliminada {
  const CategoriaEliminada({
    required this.mensaje,
    this.productosReasignados = 0,
  });

  final String mensaje;
  final int productosReasignados;
}

class ApiService {
  ApiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  // Render (plan gratuito) duerme: la primera petición puede tardar.
  static const Duration _timeout = Duration(seconds: 45);
  static const Duration _loginTimeout = Duration(seconds: 60);

  void dispose() {
    _client.close();
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('${ApiConfig.apiBaseUrl}$path');
    if (query == null || query.isEmpty) {
      return uri;
    }
    return uri.replace(queryParameters: query);
  }

  Map<String, String> _headers({required bool auth}) {
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json; charset=utf-8',
    };
    if (auth) {
      final token = ApiConfig.token;
      if (token == null || token.isEmpty) {
        throw ApiException(401, 'Tu sesión expiró. Inicia sesión de nuevo.');
      }
      headers['Authorization'] = 'Bearer $token';
    }
    // La vista previa es sólo de superadmin y vive en memoria: se anuncia
    // al backend en una cabecera para que las rutas del giro previsualizado
    // respondan y etiqueten sus datos con ese business_mode.
    final preview = ApiConfig.previewBusinessMode;
    if (preview != null && ApiConfig.isSuperAdmin) {
      headers['X-MaLife-Preview-Mode'] = preview;
    }
    return headers;
  }

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool auth = true,
    Duration? timeout,
  }) async {
    final limite = timeout ?? _timeout;
    final uri = _uri(path, query);
    late final http.Response response;

    try {
      switch (method) {
        case 'GET':
          response = await _client
              .get(uri, headers: _headers(auth: auth))
              .timeout(limite);
        case 'POST':
          response = await _client
              .post(
                uri,
                headers: _headers(auth: auth),
                body: jsonEncode(body ?? const <String, dynamic>{}),
              )
              .timeout(limite);
        case 'PATCH':
          response = await _client
              .patch(
                uri,
                headers: _headers(auth: auth),
                body: jsonEncode(body ?? const <String, dynamic>{}),
              )
              .timeout(limite);
        case 'PUT':
          response = await _client
              .put(
                uri,
                headers: _headers(auth: auth),
                body: jsonEncode(body ?? const <String, dynamic>{}),
              )
              .timeout(limite);
        case 'DELETE':
          response = await _client
              .delete(uri, headers: _headers(auth: auth))
              .timeout(limite);
        default:
          throw ApiException(400, 'Método HTTP no soportado: $method');
      }
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(
        408,
        'El internet está lento. Lo intentamos de nuevo.',
      );
    } on http.ClientException {
      throw ApiException(
        503,
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      );
    } catch (_) {
      throw ApiException(
        503,
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      );
    }

    return _decode(response);
  }

  dynamic _decode(http.Response response) {
    final raw = response.bodyBytes.isEmpty
        ? ''
        : utf8.decode(response.bodyBytes, allowMalformed: true);

    dynamic data;
    if (raw.isNotEmpty) {
      try {
        data = jsonDecode(raw);
      } catch (_) {
        data = raw;
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    if (response.statusCode == 402) {
      final detalle = data is Map ? data['detail'] : null;
      final limite = data is Map ? (data['limit'] as num?)?.toInt() : null;
      if (detalle == 'subscription_required') {
        final estado = data is Map ? (data['status'] ?? '').toString() : '';
        ApiConfig.marcarEstadoSoloLectura(estado.isEmpty ? 'expired' : estado);
        SubscriptionEvents.instance.emitir(
          const SubscriptionEvent(SubscriptionEventKind.expired),
        );
      } else if (detalle == 'subscription_expired') {
        ApiConfig.marcarSuscripcionVencida();
        SubscriptionEvents.instance.emitir(
          const SubscriptionEvent(SubscriptionEventKind.expired),
        );
      } else if (detalle == 'trial_limit_reached') {
        ApiConfig.marcarLimitePrueba();
        SubscriptionEvents.instance.emitir(
          SubscriptionEvent(
            SubscriptionEventKind.trialLimit,
            limit: limite ?? ApiConfig.freeItemLimit,
          ),
        );
      }
    }

    throw ApiException(
      response.statusCode,
      _errorMessage(data, response.statusCode),
    );
  }

  String _errorMessage(dynamic data, int statusCode) {
    // En vista previa el backend sigue protegiendo la tienda real: los
    // bloqueos por giro se explican como solo lectura, sin romper la app.
    if (statusCode == 403 && ApiConfig.enVistaPrevia) {
      return 'Estás en modo vista previa de '
          '${ApiConfig.previewModeLabel}; solo lectura para proteger '
          'los datos de tu tienda real.';
    }
    if (statusCode == 402) {
      final detalle = data is Map ? data['detail'] : null;
      if (detalle == 'trial_limit_reached') {
        return 'Límite de prueba alcanzado. Activa el plan mensual para '
            'agregar más registros.';
      }
      if (detalle == 'subscription_required') {
        return ApiConfig.esPreview
            ? 'Vista gratuita en solo lectura. Activa tu plan para editar, '
                  'cobrar y usar la IA.'
            : 'Tu plan venció. Tus datos están seguros: renueva para '
                  'seguir editando y cobrando.';
      }
      if (detalle == 'subscription_expired') {
        return 'Tu plan venció. Tus datos están seguros: renueva para '
            'seguir editando y cobrando.';
      }
      return 'Se requiere un plan activo para esta acción.';
    }
    if (data is Map && data['detail'] != null) {
      final detail = data['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        return detail;
      }
      if (detail is List) {
        final mensajes = detail
            .map((item) {
              if (item is Map) {
                return (item['msg'] ?? item.toString()).toString();
              }
              return item.toString();
            })
            .where((item) => item.trim().isNotEmpty)
            .toList();
        if (mensajes.isNotEmpty) {
          return mensajes.join('\n');
        }
      }
    }
    switch (statusCode) {
      case 401:
        return 'Usuario o contraseña incorrectos, o la sesión expiró.';
      case 403:
        return 'No tienes permisos para realizar esta acción.';
      case 404:
        return 'El recurso solicitado no existe.';
      case 409:
        return 'La operación no se pudo completar por un conflicto de datos.';
      case 422:
        return 'Revisa los datos capturados e intenta de nuevo.';
      default:
        if (statusCode >= 500) {
          return 'El servidor no está disponible. Intenta más tarde.';
        }
        return 'Error inesperado (HTTP $statusCode).';
    }
  }

  /// Despierta el backend consultando `/health` (sin sesión).
  Future<void> verificarSalud({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    await _request('GET', '/health', auth: false, timeout: timeout);
  }

  /// Perfil del usuario autenticado (GET /auth/me).
  Future<Map<String, dynamic>> getPerfil() async {
    final data = await _request('GET', '/auth/me');
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return const <String, dynamic>{};
  }

  Future<LoginResult> login({
    required String username,
    required String password,
    void Function()? onColdStart,
  }) async {
    // Render puede tardar en despertar: reintenta en silencio ante timeout
    // o error de red antes de reportar un fallo.
    const intentos = 3;
    for (var intento = 0; intento < intentos; intento++) {
      try {
        final data = await _request(
          'POST',
          '/auth/login',
          auth: false,
          timeout: _loginTimeout,
          body: {'username': username, 'password': password},
        );
        if (data is! Map) {
          throw ApiException(
            500,
            'Respuesta inválida del servidor al iniciar sesión.',
          );
        }
        return LoginResult(
          accessToken: (data['access_token'] ?? '').toString(),
          tokenType: (data['token_type'] ?? 'bearer').toString(),
          tienda: (data['tienda'] ?? 'MaLife').toString(),
          tiendaId: data['tienda_id']?.toString(),
          role: data['role']?.toString(),
          storeId: data['store_id']?.toString(),
          employeeName: data['employee_name']?.toString(),
          businessMode: data['business_mode']?.toString(),
          subscriptionStatus: data['subscription_status']?.toString(),
          freeItemLimit: (data['free_item_limit'] as num?)?.toInt() ?? 10,
          subscriptionExpiresAt: DateTime.tryParse(
            (data['subscription_expires_at'] ?? '').toString(),
          )?.toLocal(),
          subscriptionRecordCount:
              (data['subscription_record_count'] as num?)?.toInt() ?? 0,
          language: data['language']?.toString(),
          currencyCode: data['currency_code']?.toString(),
          currencySymbol: data['currency_symbol']?.toString(),
          countryPhoneCode: data['country_phone_code']?.toString(),
          timezone: data['timezone']?.toString(),
          country: data['country']?.toString(),
        );
      } on ApiException catch (error) {
        final reintentable = error.statusCode == 408 || error.statusCode == 503;
        if (!reintentable || intento == intentos - 1) {
          rethrow;
        }
        debugPrint(
          'Render aún despertando (intento ${intento + 1}/$intentos): '
          '${error.message}',
        );
        onColdStart?.call();
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    throw ApiException(503, 'No se pudo conectar con el servidor.');
  }

  /// Crea un negocio nuevo con su usuario administrador y devuelve su sesión.
  Future<LoginResult> registrarNegocio({
    required String nombreTienda,
    required String username,
    required String password,
    String businessMode = 'retail',
    String country = 'MX',
  }) async {
    final data = await _request(
      'POST',
      '/auth/register',
      auth: false,
      body: {
        'nombre_tienda': nombreTienda.trim(),
        'username': username.trim(),
        'password': password,
        'business_mode': businessMode,
        'country': country.trim().toUpperCase(),
      },
    );
    if (data is! Map) {
      throw ApiException(
        500,
        'Respuesta inválida del servidor al crear el negocio.',
      );
    }
    return LoginResult(
      accessToken: (data['access_token'] ?? '').toString(),
      tokenType: (data['token_type'] ?? 'bearer').toString(),
      tienda: (data['tienda'] ?? nombreTienda).toString(),
      tiendaId: data['tienda_id']?.toString(),
      role: data['role']?.toString() ?? 'owner',
      storeId: data['store_id']?.toString(),
      employeeName: data['employee_name']?.toString() ?? 'Dueño',
      businessMode: data['business_mode']?.toString() ?? businessMode,
      subscriptionStatus: data['subscription_status']?.toString(),
      freeItemLimit: (data['free_item_limit'] as num?)?.toInt() ?? 10,
      subscriptionExpiresAt: DateTime.tryParse(
        (data['subscription_expires_at'] ?? '').toString(),
      )?.toLocal(),
      subscriptionRecordCount:
          (data['subscription_record_count'] as num?)?.toInt() ?? 0,
      language: data['language']?.toString(),
      currencyCode: data['currency_code']?.toString(),
      currencySymbol: data['currency_symbol']?.toString(),
      countryPhoneCode: data['country_phone_code']?.toString(),
      timezone: data['timezone']?.toString(),
      country: data['country']?.toString(),
    );
  }

  Future<List<Producto>> getProductos({
    String q = '',
    bool soloPendientes = false,
    bool libres = false,
    String? category,
    int? limit,
    int skip = 0,
    String? modulo,
    String? shelfId,
  }) async {
    final term = q.trim();
    final query = <String, String>{
      if (term.isNotEmpty) 'q': term,
      if (soloPendientes) 'pending_only': 'true',
      if (libres) 'libres': 'true',
      if (category != null && category.trim().isNotEmpty)
        'category': category.trim(),
      if (limit != null) 'limit': '$limit',
      if (skip > 0) 'skip': '$skip',
      if (modulo != null && modulo.isNotEmpty) 'modulo': modulo,
      if (shelfId != null && shelfId.isNotEmpty) 'shelf_id': shelfId,
    };
    final data = await _request(
      'GET',
      '/productos',
      query: query.isEmpty ? null : query,
    );
    if (data is! List) {
      throw ApiException(
        500,
        'La lista de productos tiene un formato inválido.',
      );
    }
    return data
        .whereType<Map>()
        .map((item) => Producto.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Alta rápida con escáner: solo código de barras y nombre.
  ///
  /// Si el código ya existe el backend suma `+1` a las existencias y devuelve
  /// `action: "incremented"`; si es nuevo lo crea sin precio (`"created"`).
  Future<AltaExpressResult> altaExpress({
    required String barcode,
    required String nombre,
    String especificaciones = '',
    String? categoria,
  }) async {
    final data = await _request(
      'POST',
      '/productos/express',
      body: {
        'barcode': barcode.trim(),
        'name': nombre.trim(),
        if (especificaciones.trim().isNotEmpty)
          'specifications': especificaciones.trim(),
        if (categoria != null && categoria.trim().isNotEmpty)
          'category': categoria.trim(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida en el alta rápida.');
    }
    final json = Map<String, dynamic>.from(data);
    return AltaExpressResult(
      producto: Producto.fromJson(json),
      action: (json['action'] ?? 'created').toString(),
    );
  }

  /// Edición completa de un producto (nombre, código, precio, stock, specs).
  Future<Producto> actualizarProducto(
    String id, {
    String? nombre,
    String? barcode,
    double? precioVenta,
    int? cantidad,
    String? categoria,
    String? modulo,
    String? shelfId,
    bool limpiarShelf = false,
    dynamic especificaciones,
    bool limpiarEspecificaciones = false,
  }) async {
    final body = <String, dynamic>{
      'nombre': ?nombre,
      'precio_venta': ?precioVenta,
      'cantidad': ?cantidad,
      'categoria': ?categoria,
      'modulo': ?modulo,
      if (shelfId != null)
        'shelf_id': shelfId
      else if (limpiarShelf)
        'shelf_id': null,
      if (especificaciones != null || limpiarEspecificaciones)
        'especificaciones': especificaciones,
    };
    // Sólo se envía `barcode` cuando cambió: enviar `null`/vacío sin querer
    // borraría el código de barras del producto existente.
    if (barcode != null) {
      body['barcode'] = barcode;
    }
    final data = await _request('PUT', '/productos/$id', body: body);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar el producto.');
    }
    return Producto.fromJson(Map<String, dynamic>.from(data));
  }

  /// Edita campos de ferretería enviando sólo lo indicado.
  Future<Producto> actualizarProductoCampos(
    String id,
    Map<String, dynamic> cambios,
  ) async {
    final data = await _request('PUT', '/productos/$id', body: cambios);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar el producto.');
    }
    return Producto.fromJson(Map<String, dynamic>.from(data));
  }

  /// Busca un producto por su código de barras exacto.
  ///
  /// Devuelve `null` cuando el código no está registrado (HTTP 404), para que
  /// la consulta rápida de precio pueda ofrecer darlo de alta.
  Future<Producto?> buscarPorCodigo(String codigo) async {
    final limpio = cleanBarcode(codigo);
    if (limpio.isEmpty) {
      return null;
    }

    // Normalización de ceros iniciales + UPC-A/EAN-13: prueba variantes.
    for (final variante in barcodeVariants(limpio)) {
      try {
        final data = await _request(
          'GET',
          '/productos/codigo/${Uri.encodeComponent(variante)}',
        );
        if (data is! Map) {
          throw ApiException(500, 'Respuesta inválida del servidor.');
        }
        return Producto.fromJson(Map<String, dynamic>.from(data));
      } on ApiException catch (error) {
        if (error.statusCode == 404) {
          continue;
        }
        rethrow;
      }
    }

    // Respaldo para etiqueta rota/arrugada: buscar por los últimos dígitos.
    try {
      final data = await _request('GET', '/productos', query: {'q': limpio});
      if (data is List) {
        for (final raw in data.whereType<Map>()) {
          final json = Map<String, dynamic>.from(raw);
          final barcode = (json['barcode'] ?? '').toString();
          if (barcode.isEmpty) {
            continue;
          }
          if (barcode == limpio ||
              barcode.endsWith(limpio) ||
              barcode.contains(limpio)) {
            return Producto.fromJson(json);
          }
        }
      }
    } on ApiException catch (error) {
      if (error.statusCode != 404) {
        rethrow;
      }
    }
    return null;
  }

  Future<Producto> obtenerProducto(String id) async {
    final data = await _request('GET', '/productos/$id');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del servidor.');
    }
    return Producto.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Producto> crearProducto(ProductoInput input) async {
    final data = await _request('POST', '/productos', body: input.toJson());
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear el producto.');
    }
    return Producto.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Producto> ajustarStock(String id, int delta) async {
    final data = await _request(
      'PATCH',
      '/productos/$id/ajustar',
      body: {'delta': delta},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al ajustar el stock.');
    }
    return Producto.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarProducto(String id) async {
    final data = await _request('DELETE', '/productos/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Producto eliminado correctamente.';
  }

  Future<List<Factura>> getFacturas({int limite = 100}) async {
    final data = await _request(
      'GET',
      '/facturas',
      query: {'limite': '$limite'},
    );
    if (data is! List) {
      throw ApiException(
        500,
        'La lista de facturas tiene un formato inválido.',
      );
    }
    return data
        .whereType<Map>()
        .map((item) => Factura.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Factura> cobrarVenta(
    List<FacturaItem> items, {
    double? montoRecibido,
    List<Deduccion> deducciones = const <Deduccion>[],
    String? entryMethod,
  }) async {
    final body = <String, dynamic>{
      'items': items.map((item) => item.toJson()).toList(),
      if (deducciones.isNotEmpty)
        'deductions': deducciones.map((resta) => resta.toJson()).toList(),
      if (entryMethod != null && entryMethod.isNotEmpty)
        'entry_method': entryMethod,
    };
    if (montoRecibido != null) {
      body['monto_recibido'] = montoRecibido;
    }
    final data = await _request('POST', '/ventas/cobrar', body: body);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cobrar la venta.');
    }
    return Factura.fromJson(Map<String, dynamic>.from(data));
  }

  /// Catálogo de categorías del backend (incluye las creadas en la app).
  Future<List<String>> getCategorias() async {
    final items = await getCategoriasDetalladas();
    return items.map((item) => item.nombre).toList();
  }

  /// Catálogo con `id` y bandera `base` (solo las personalizadas se borran).
  Future<List<CategoriaItem>> getCategoriasDetalladas() async {
    final data = await _request('GET', '/categories');
    if (data is! List) {
      throw ApiException(500, 'La lista de categorías es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) {
          final categoria = CategoriaItem.fromJson(
            Map<String, dynamic>.from(item),
          );
          return categoria;
        })
        .where((item) => item.nombre.isNotEmpty)
        .toList();
  }

  /// Crea una categoría nueva y devuelve su nombre normalizado.
  Future<String> crearCategoria(String nombre) async {
    final creada = await crearCategoriaDetallada(nombre);
    return creada.nombre;
  }

  /// Crea una categoría nueva y devuelve el registro con su `id`.
  Future<CategoriaItem> crearCategoriaDetallada(String nombre) async {
    final data = await _request(
      'POST',
      '/categories',
      body: {'name': nombre.trim()},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear la categoría.');
    }
    final item = CategoriaItem.fromJson(Map<String, dynamic>.from(data));
    return CategoriaItem(
      id: item.id,
      nombre: item.nombre.isEmpty ? nombre.trim() : item.nombre,
      base: item.base,
    );
  }

  /// Cuenta productos y platillos que usan una categoría.
  Future<int> contarProductosCategoria(String id) async {
    final data = await _request('GET', '/categories/$id/usage');
    if (data is! Map) {
      return 0;
    }
    final total = (data['total'] as num?)?.toInt();
    if (total != null) {
      return total;
    }
    final productos = (data['productos'] as num?)?.toInt() ?? 0;
    final platillos = (data['platillos'] as num?)?.toInt() ?? 0;
    return productos + platillos;
  }

  /// Elimina una categoría personalizada; el backend reasigna sus productos
  /// a `Sin categoría` con `update_many`.
  Future<CategoriaEliminada> eliminarCategoria(String id) async {
    final data = await _request('DELETE', '/categories/$id');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al eliminar la categoría.');
    }
    return CategoriaEliminada(
      mensaje: (data['mensaje'] ?? 'Categoría eliminada correctamente.')
          .toString(),
      productosReasignados:
          (data['productos_reasignados'] as num?)?.toInt() ?? 0,
    );
  }

  // ---------------------------------------------------------------------
  // Fiado / Deudores
  // ---------------------------------------------------------------------
  Future<DeudoresResumen> getDeudores() async {
    final data = await _request('GET', '/debtors');
    if (data is! Map) {
      throw ApiException(
        500,
        'La lista de deudores tiene un formato inválido.',
      );
    }
    return DeudoresResumen.fromJson(Map<String, dynamic>.from(data));
  }

  /// Crea una cuenta de fiado o suma a la persona existente con ese nombre.
  Future<Deudor> crearDeudor({
    required String nombre,
    String? motivo,
    String? telefono,
    List<DeudorItem> items = const <DeudorItem>[],
    double? total,
  }) async {
    final data = await _request(
      'POST',
      '/debtors',
      body: {
        'name': nombre.trim(),
        if ((motivo ?? '').trim().isNotEmpty) 'reason': motivo!.trim(),
        if ((telefono ?? '').trim().isNotEmpty) 'telefono': telefono!.trim(),
        if (items.isNotEmpty)
          'items': items.map((item) => item.toJson()).toList(),
        'total_debt': ?total,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar la cuenta.');
    }
    return Deudor.fromJson(Map<String, dynamic>.from(data));
  }

  /// Anota más productos o monto a una cuenta existente.
  Future<Deudor> cargarDeuda(
    String id, {
    List<DeudorItem> items = const <DeudorItem>[],
    double? monto,
    String? motivo,
  }) async {
    final data = await _request(
      'POST',
      '/debtors/$id/charge',
      body: {
        if (items.isNotEmpty)
          'items': items.map((item) => item.toJson()).toList(),
        'amount': ?monto,
        if ((motivo ?? '').trim().isNotEmpty) 'reason': motivo!.trim(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al anotar la deuda.');
    }
    return Deudor.fromJson(Map<String, dynamic>.from(data));
  }

  /// Aplica un abono o liquida la cuenta.
  Future<PagoResultado> pagarDeuda(
    String id, {
    required double monto,
    bool registrarEnCorte = false,
  }) async {
    final data = await _request(
      'POST',
      '/debtors/$id/pay',
      body: {'amount': monto, if (registrarEnCorte) 'registrar_en_corte': true},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al registrar el abono.');
    }
    return PagoResultado.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarDeudor(String id) async {
    final data = await _request('DELETE', '/debtors/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Cuenta eliminada.';
  }

  // ---------------------------------------------------------------------
  // Importes (envases) y Encargos
  // ---------------------------------------------------------------------
  Future<List<Deposito>> getDepositos() async {
    final data = await _request('GET', '/deposits');
    if (data is! List) {
      throw ApiException(500, 'La lista de importes es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Deposito.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Deposito> crearDeposito({
    required String nombre,
    required int envases,
    required bool prestado,
    required double dineroARegresar,
  }) async {
    final data = await _request(
      'POST',
      '/deposits',
      body: {
        'name': nombre.trim(),
        'bottles_count': envases,
        'is_borrowed': prestado,
        'refund_amount': prestado ? 0 : dineroARegresar,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar el importe.');
    }
    return Deposito.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarDeposito(String id) async {
    final data = await _request('DELETE', '/deposits/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Importe entregado.';
  }

  Future<List<Encargo>> getEncargos() async {
    final data = await _request('GET', '/orders');
    if (data is! List) {
      throw ApiException(500, 'La lista de encargos es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Encargo.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Encargo> crearEncargo({
    required String nombre,
    required String descripcion,
  }) async {
    final data = await _request(
      'POST',
      '/orders',
      body: {'name': nombre.trim(), 'description': descripcion.trim()},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar el encargo.');
    }
    return Encargo.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarEncargo(String id) async {
    final data = await _request('DELETE', '/orders/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Encargo entregado.';
  }

  // ---------------------------------------------------------------------
  // Empleados (solo dueño)
  // ---------------------------------------------------------------------
  Future<List<Empleado>> getEmpleados() async {
    final data = await _request('GET', '/employees');
    if (data is! List) {
      throw ApiException(500, 'La lista de empleados es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Empleado.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Empleado> crearEmpleado({
    required String nombre,
    required String usuario,
    required String password,
  }) async {
    final data = await _request(
      'POST',
      '/employees',
      body: {
        'name': nombre.trim(),
        'username': usuario.trim(),
        'password': password,
        'role': 'cashier',
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear el empleado.');
    }
    return Empleado.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Empleado> actualizarEmpleado(
    String id, {
    String? nombre,
    String? usuario,
    String? password,
    bool? activo,
  }) async {
    final data = await _request(
      'PATCH',
      '/employees/$id',
      body: {
        'name': ?nombre,
        'username': ?usuario,
        'password': ?password,
        'active': ?activo,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al actualizar el empleado.');
    }
    return Empleado.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarEmpleado(String id) async {
    final data = await _request('DELETE', '/employees/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Empleado eliminado.';
  }

  // ---------------------------------------------------------------------
  // Panel de Super Administrador
  // ---------------------------------------------------------------------
  Future<List<AdminStore>> getAdminStores() async {
    final data = await _request('GET', '/admin/stores');
    if (data is! List) {
      throw ApiException(500, 'La lista de tiendas es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => AdminStore.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Suscripciones de todas las tiendas con su conteo de registros.
  Future<List<AdminSuscripcion>> getAdminSubscriptions() async {
    final data = await _request('GET', '/admin/stores/subscriptions');
    if (data is! List) {
      throw ApiException(500, 'La lista de suscripciones es inválida.');
    }
    return data
        .whereType<Map>()
        .map(
          (item) => AdminSuscripcion.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// Activa/renueva días o vuelve vitalicia una suscripción.
  Future<AdminSuscripcion> activarPlanAdmin(
    String id, {
    Object days = 30,
    String? notes,
  }) async {
    final data = await _request(
      'POST',
      '/admin/stores/$id/activate-plan',
      body: {'days': days, 'notes': ?notes},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al activar el plan.');
    }
    return AdminSuscripcion.fromJson(Map<String, dynamic>.from(data));
  }

  /// Marca la suscripción como vencida (pruebas o falta de pago).
  Future<AdminSuscripcion> expirarPlanAdmin(String id) async {
    final data = await _request('POST', '/admin/stores/$id/expire-plan');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al vencer el plan.');
    }
    return AdminSuscripcion.fromJson(Map<String, dynamic>.from(data));
  }

  /// Detalle de una tienda (queda auditado como acceso de soporte).
  Future<AdminStore> getAdminStoreDetalle(String id) async {
    final data = await _request('GET', '/admin/stores/$id');
    if (data is! Map) {
      throw ApiException(500, 'Detalle de tienda inválido.');
    }
    return AdminStore.fromJson(Map<String, dynamic>.from(data));
  }

  Future<AdminStore> cambiarEstadoTienda(String id, String status) async {
    final data = await _request(
      'PATCH',
      '/admin/stores/$id/status',
      body: {'status': status},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cambiar el estado.');
    }
    return AdminStore.fromJson(Map<String, dynamic>.from(data));
  }

  Future<AdminStore> cambiarPlanTienda(
    String id, {
    required String plan,
    String? paymentStatus,
    DateTime? paidUntil,
  }) async {
    final data = await _request(
      'PATCH',
      '/admin/stores/$id/plan',
      body: {
        'plan': plan,
        'payment_status': ?paymentStatus,
        if (paidUntil != null)
          'paid_until': paidUntil.toUtc().toIso8601String(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cambiar el plan.');
    }
    return AdminStore.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> restablecerAcceso(
    String id, {
    String? nuevaPassword,
    String? empleadoId,
    bool? activo,
  }) async {
    final data = await _request(
      'POST',
      '/admin/stores/$id/reset-access',
      body: {
        'new_password': ?nuevaPassword,
        'employee_id': ?empleadoId,
        'active': ?activo,
      },
    );
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Acceso actualizado.';
  }

  Future<List<AuditLog>> getAuditLogs({
    String? storeId,
    String? action,
    int limite = 100,
  }) async {
    final data = await _request(
      'GET',
      '/admin/audit-logs',
      query: {
        'limite': '$limite',
        if (storeId != null && storeId.isNotEmpty) 'store_id': storeId,
        if (action != null && action.isNotEmpty) 'action': action,
      },
    );
    if (data is! List) {
      throw ApiException(500, 'El registro de actividad es inválido.');
    }
    return data
        .whereType<Map>()
        .map((item) => AuditLog.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<List<ApiErrorLog>> getAdminErrors({int limite = 50}) async {
    final data = await _request(
      'GET',
      '/admin/errors',
      query: {'limite': '$limite'},
    );
    if (data is! List) {
      throw ApiException(500, 'La lista de errores es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => ApiErrorLog.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  // ---------------------------------------------------------------------
  // Turnos y corte del Modo Comida
  // ---------------------------------------------------------------------
  Future<Turno?> getTurnoActual() async {
    final data = await _request('GET', '/shifts/current');
    if (data is! Map) {
      return null;
    }
    return Turno.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Turno> abrirTurno(double fondoInicial) async {
    final data = await _request(
      'POST',
      '/shifts/open',
      body: {'opening_cash': fondoInicial},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al abrir el turno.');
    }
    return Turno.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Turno> cerrarTurno(String id, double actual) async {
    final data = await _request(
      'POST',
      '/shifts/$id/close',
      body: {'actual_cash': actual},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cerrar el turno.');
    }
    return Turno.fromJson(Map<String, dynamic>.from(data));
  }

  Future<List<Turno>> getTurnos({int limite = 7}) async {
    final data = await _request('GET', '/shifts', query: {'limite': '$limite'});
    if (data is! List) {
      throw ApiException(500, 'La lista de turnos es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Turno.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<CorteComida> getCorteComida({
    String? fecha,
    String rango = 'day',
    String? turnoId,
  }) async {
    final data = await _request(
      'GET',
      '/reportes/food-summary',
      query: {
        'range': rango,
        if (fecha != null && fecha.isNotEmpty) 'date': fecha,
        if (turnoId != null && turnoId.isNotEmpty) 'shift_id': turnoId,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'El corte tiene un formato inválido.');
    }
    return CorteComida.fromJson(Map<String, dynamic>.from(data));
  }

  // ---------------------------------------------------------------------
  // Modo Ferretería: cotizaciones y asistente
  // ---------------------------------------------------------------------
  Future<List<Cotizacion>> getCotizaciones({String? estado}) async {
    final data = await _request(
      'GET',
      '/hardware-quotes',
      query: estado == null || estado.isEmpty ? null : {'status': estado},
    );
    if (data is! List) {
      throw ApiException(500, 'La lista de cotizaciones es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Cotizacion.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Cotizacion> crearCotizacion({
    String? cliente,
    String? telefono,
    String? proyecto,
    required List<CotizacionItem> items,
  }) async {
    final data = await _request(
      'POST',
      '/hardware-quotes',
      body: {
        'customer_name': ?cliente,
        'customer_phone': ?telefono,
        'project_name': ?proyecto,
        'items': items.map((i) => i.toJson()).toList(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear la cotización.');
    }
    return Cotizacion.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Cotizacion> actualizarCotizacion(
    String id,
    Map<String, dynamic> cambios,
  ) async {
    final data = await _request('PATCH', '/hardware-quotes/$id', body: cambios);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar la cotización.');
    }
    return Cotizacion.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarCotizacion(String id) async {
    final data = await _request('DELETE', '/hardware-quotes/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Cotización eliminada.';
  }

  /// Convierte la cotización en venta (cobra y descuenta inventario).
  Future<Map<String, dynamic>> convertirCotizacion(String id) async {
    final data = await _request('POST', '/hardware-quotes/$id/convert-to-sale');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al convertir la cotización.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Lista los anaqueles / secciones de la ferretería.
  Future<List<Anaquel>> getAnaqueles() async {
    final data = await _request('GET', '/hardware-shelves');
    if (data is! List) {
      throw ApiException(500, 'La lista de anaqueles es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Anaquel.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Anaquel> crearAnaquel(
    String nombre, {
    String? codigo,
    String? descripcion,
    int? orden,
  }) async {
    final limpio = nombre.trim();
    if (limpio.isEmpty) {
      throw ApiException(400, 'Escribe el nombre del anaquel.');
    }
    // store_id y business_mode los deriva el backend del JWT/sesión; nunca
    // se envían en el cuerpo.
    final data = await _request(
      'POST',
      '/hardware-shelves',
      body: {
        'nombre': limpio,
        'code': (codigo ?? '').trim(),
        'description': (descripcion ?? '').trim(),
        'sort_order': ?orden,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear el anaquel.');
    }
    return Anaquel.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Anaquel> actualizarAnaquel(
    String id,
    String nombre, {
    String? codigo,
    String? descripcion,
    int? orden,
  }) async {
    final data = await _request(
      'PATCH',
      '/hardware-shelves/$id',
      body: {
        'nombre': nombre.trim(),
        'code': (codigo ?? '').trim(),
        'description': (descripcion ?? '').trim(),
        'sort_order': ?orden,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar el anaquel.');
    }
    return Anaquel.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarAnaquel(String id) async {
    final data = await _request('DELETE', '/hardware-shelves/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Anaquel eliminado.';
  }

  /// Interpreta lenguaje libre de ferretería (medidas, calibres, fracciones).
  Future<Map<String, dynamic>> parseHardware(String texto) async {
    final data = await _request(
      'POST',
      '/voice/parse-hardware',
      body: {'text': texto},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del asistente.');
    }
    return Map<String, dynamic>.from(data);
  }

  // ---------------------------------------------------------------------
  // Escáner de notas / facturas de proveedor
  // ---------------------------------------------------------------------
  /// Sube un archivo PDF y lo interpreta como una nota (texto + Groq o tabla MaLife).
  Future<NotaProveedorParse> parseInvoicePdf({
    required List<int> bytes,
    required String filename,
  }) async {
    final uri = _uri('/invoices/parse-pdf');
    final request = http.MultipartRequest('POST', uri);
    request.headers['Accept'] = 'application/json';
    final token = ApiConfig.token;
    if (token == null || token.isEmpty) {
      throw ApiException(401, 'Tu sesión expiró. Inicia sesión de nuevo.');
    }
    request.headers['Authorization'] = 'Bearer $token';
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: filename,
        contentType: MediaType('application', 'pdf'),
      ),
    );

    final http.Response response;
    try {
      final streamed = await _client.send(request).timeout(_timeout);
      response = await http.Response.fromStream(streamed);
    } on TimeoutException {
      throw ApiException(
        408,
        'El internet está lento. Lo intentamos de nuevo.',
      );
    } on http.ClientException {
      throw ApiException(
        503,
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      );
    }
    final data = _decode(response);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del escáner de notas.');
    }
    return NotaProveedorParse.fromJson(Map<String, dynamic>.from(data));
  }

  /// Sube una foto (o texto OCR) y recibe los renglones sugeridos.
  Future<NotaProveedorParse> parseInvoicePhoto({
    List<int>? bytes,
    String filename = 'nota.jpg',
    String? text,
    String? itemsJson,
    String? supplier,
  }) async {
    final uri = _uri('/invoices/parse-photo');
    final request = http.MultipartRequest('POST', uri);
    request.headers['Accept'] = 'application/json';
    final token = ApiConfig.token;
    if (token == null || token.isEmpty) {
      throw ApiException(401, 'Tu sesión expiró. Inicia sesión de nuevo.');
    }
    request.headers['Authorization'] = 'Bearer $token';
    if ((text ?? '').trim().isNotEmpty) {
      request.fields['text'] = text!.trim();
    }
    if ((itemsJson ?? '').isNotEmpty) {
      request.fields['items_json'] = itemsJson!;
    }
    if ((supplier ?? '').trim().isNotEmpty) {
      request.fields['supplier'] = supplier!.trim();
    }
    if (bytes != null && bytes.isNotEmpty) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: filename,
          contentType: MediaType('image', 'jpeg'),
        ),
      );
    }

    final http.Response response;
    try {
      final streamed = await _client.send(request).timeout(_timeout);
      response = await http.Response.fromStream(streamed);
    } on TimeoutException {
      throw ApiException(
        408,
        'El internet está lento. Lo intentamos de nuevo.',
      );
    } on http.ClientException {
      throw ApiException(
        503,
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      );
    }
    final data = _decode(response);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del escáner de notas.');
    }
    return NotaProveedorParse.fromJson(Map<String, dynamic>.from(data));
  }

  /// Interpreta la lista dictada por el proveedor (subtotales del servidor).
  Future<NotaCreador> parseSupplierNote(String texto) async {
    final data = await _request(
      'POST',
      '/supplier-notes/parse-voice',
      body: {'text': texto.trim(), 'lang': AppSettings.language},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del creador de notas.');
    }
    return NotaCreador.fromJson(Map<String, dynamic>.from(data));
  }

  /// Aplica la nota confirmada: actualiza existentes y crea nuevos.
  Future<NotaAplicada> applyInvoiceItems(
    List<NotaProveedorItem> items, {
    String? proveedor,
  }) async {
    final data = await _request(
      'POST',
      '/invoices/apply',
      body: {
        'supplier': ?proveedor?.trim(),
        'items': items.map((i) => i.toJson()).toList(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar la nota.');
    }
    return NotaAplicada.fromJson(Map<String, dynamic>.from(data));
  }

  // ---------------------------------------------------------------------
  // Proveedores y agenda de llegadas
  // ---------------------------------------------------------------------
  Future<List<Proveedor>> getProveedores() async {
    final data = await _request('GET', '/suppliers');
    if (data is! List) {
      throw ApiException(500, 'La lista de proveedores es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Proveedor.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Proveedor> crearProveedor({
    required String nombre,
    required DateTime proximaVisita,
    String recurrencia = 'once',
    String? telefono,
    String? notaProductos,
    double montoPorPagar = 0.0,
    DateTime? fechaProximoPago,
    String? notaDeuda,
  }) async {
    final data = await _request(
      'POST',
      '/suppliers',
      body: {
        'name': nombre.trim(),
        'phone': ?telefono?.trim(),
        'products_note': ?notaProductos?.trim(),
        'next_visit_date': proximaVisita.toUtc().toIso8601String(),
        'recurrence': recurrencia,
        'monto_por_pagar': montoPorPagar,
        'fecha_proximo_pago': fechaProximoPago?.toUtc().toIso8601String(),
        'nota_deuda': notaDeuda?.trim(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear el proveedor.');
    }
    return Proveedor.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Proveedor> cambiarEstadoProveedor(
    String id, {
    required String estado,
    DateTime? proximaVisita,
    String? nota,
  }) async {
    final data = await _request(
      'PATCH',
      '/suppliers/$id/status',
      body: {
        'status': estado,
        if (proximaVisita != null)
          'next_visit_date': proximaVisita.toUtc().toIso8601String(),
        'note': ?nota?.trim(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al actualizar el proveedor.');
    }
    return Proveedor.fromJson(Map<String, dynamic>.from(data));
  }

  /// Actualización parcial de un proveedor (saldo, fecha de pago, nota).
  Future<Proveedor> actualizarProveedor(
    String id, {
    double? montoPorPagar,
    DateTime? fechaProximoPago,
    String? notaDeuda,
  }) async {
    final data = await _request(
      'PATCH',
      '/suppliers/$id',
      body: {
        'monto_por_pagar': montoPorPagar,
        'fecha_proximo_pago': fechaProximoPago?.toUtc().toIso8601String(),
        'nota_deuda': notaDeuda?.trim(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al actualizar el proveedor.');
    }
    return Proveedor.fromJson(Map<String, dynamic>.from(data));
  }

  /// Abono / marca como pagado: el saldo pendiente pasa a cero.
  Future<Proveedor> abonarProveedor(String id) async {
    return actualizarProveedor(id, montoPorPagar: 0.0);
  }

  Future<String> eliminarProveedor(String id) async {
    final data = await _request('DELETE', '/suppliers/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Proveedor eliminado.';
  }

  // ---------------------------------------------------------------------
  // Modo Ganado / Rancho
  // ---------------------------------------------------------------------
  Future<List<Animal>> getAnimales({String? estado, String? especie}) async {
    final data = await _request(
      'GET',
      '/livestock',
      query: {'status': ?estado, 'species': ?especie},
    );
    if (data is! List) {
      throw ApiException(500, 'La lista de animales es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Animal.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Animal> crearAnimal(Map<String, dynamic> datos) async {
    final data = await _request('POST', '/livestock', body: datos);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar el animal.');
    }
    return Animal.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Animal> actualizarAnimal(
    String id,
    Map<String, dynamic> cambios,
  ) async {
    final data = await _request('PATCH', '/livestock/$id', body: cambios);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar el animal.');
    }
    return Animal.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Animal> venderAnimal(
    String id, {
    double? precio,
    String? comprador,
    String? notas,
    DateTime? fecha,
  }) async {
    final data = await _request(
      'POST',
      '/livestock/$id/sell',
      body: {
        'sale_price': ?precio,
        'buyer_name': ?comprador,
        'sale_notes': ?notas,
        if (fecha != null) 'sold_at': fecha.toUtc().toIso8601String(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al vender el animal.');
    }
    return Animal.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarAnimal(String id) async {
    final data = await _request('DELETE', '/livestock/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Animal eliminado.';
  }

  /// Linaje completo (madre, padre y crías) en una sola llamada.
  Future<Lineaje> getLinaje(String id) async {
    final data = await _request('GET', '/livestock/$id/lineage');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del linaje.');
    }
    return Lineaje.fromJson(Map<String, dynamic>.from(data));
  }

  /// Árbol de descendencia completo (raíz → crías → nietos).
  Future<ArbolAnimal> getArbolAnimal(String id) async {
    final data = await _request('GET', '/livestock/$id/tree');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del árbol genealógico.');
    }
    try {
      return ArbolGanadoRespuesta.fromJson(
        Map<String, dynamic>.from(data),
      ).raiz;
    } on FormatException catch (error) {
      throw ApiException(500, error.message);
    }
  }

  /// Crías (hijos) registradas de un animal.
  Future<(int, List<Cria>)> getCrias(String id) async {
    final data = await _request('GET', '/livestock/$id/offspring');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida de las crías.');
    }
    final total = (data['total'] as num?)?.toInt() ?? 0;
    final crias =
        ((data['crias'] ?? data['offspring']) as List?)
            ?.whereType<Map>()
            .map((item) => Cria.fromJson(Map<String, dynamic>.from(item)))
            .toList() ??
        <Cria>[];
    return (total, crias);
  }

  Future<List<Insumo>> getInsumos() async {
    final data = await _request('GET', '/ranch-supplies');
    if (data is! List) {
      throw ApiException(500, 'La lista de insumos es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Insumo.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<Insumo> crearInsumo(Map<String, dynamic> datos) async {
    final data = await _request('POST', '/ranch-supplies', body: datos);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar el insumo.');
    }
    return Insumo.fromJson(Map<String, dynamic>.from(data));
  }

  Future<Insumo> actualizarInsumo(
    String id,
    Map<String, dynamic> cambios,
  ) async {
    final data = await _request('PATCH', '/ranch-supplies/$id', body: cambios);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar el insumo.');
    }
    return Insumo.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarInsumo(String id) async {
    final data = await _request('DELETE', '/ranch-supplies/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Insumo eliminado.';
  }

  // ---------------------------------------------------------------------
  // Modo Comida: menú y cuentas abiertas
  // ---------------------------------------------------------------------
  Future<List<MenuItem>> getMenu({String? categoria}) async {
    final data = await _request(
      'GET',
      '/menu-items',
      query: categoria == null || categoria.isEmpty
          ? null
          : {'category': categoria},
    );
    if (data is! List) {
      throw ApiException(500, 'El menú tiene un formato inválido.');
    }
    return data
        .whereType<Map>()
        .map((item) => MenuItem.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<MenuItem> crearMenu(MenuItem item) async {
    final data = await _request(
      'POST',
      '/menu-items',
      body: {
        'name': item.nombre,
        'category': item.categoria,
        'price': item.precio,
        'cost': item.costo,
        'available': item.disponible,
        'modifier_groups': item.grupos,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al crear el platillo.');
    }
    return MenuItem.fromJson(Map<String, dynamic>.from(data));
  }

  Future<MenuItem> actualizarMenu(
    String id,
    Map<String, dynamic> cambios,
  ) async {
    final data = await _request('PUT', '/menu-items/$id', body: cambios);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar el platillo.');
    }
    return MenuItem.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarMenu(String id) async {
    final data = await _request('DELETE', '/menu-items/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Platillo eliminado.';
  }

  Future<List<PedidoAbierto>> getPedidos({String? tipo}) async {
    final data = await _request(
      'GET',
      '/open-orders',
      query: tipo == null || tipo.isEmpty ? null : {'order_type': tipo},
    );
    if (data is! List) {
      throw ApiException(500, 'Las cuentas tienen un formato inválido.');
    }
    return data
        .whereType<Map>()
        .map((item) => PedidoAbierto.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  Future<PedidoAbierto> crearPedido({
    required String tipo,
    required String etiqueta,
    required List<PedidoItem> items,
    String? cliente,
    String? telefono,
    String? direccion,
    String? horaRecoger,
  }) async {
    final data = await _request(
      'POST',
      '/open-orders',
      body: {
        'order_type': tipo,
        'label': etiqueta,
        'customer_name': ?cliente,
        'customer_phone': ?telefono,
        'address': ?direccion,
        'pickup_time': ?horaRecoger,
        'items': items.map((item) => item.toJson()).toList(),
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al abrir la cuenta.');
    }
    return PedidoAbierto.fromJson(Map<String, dynamic>.from(data));
  }

  Future<PedidoAbierto> actualizarPedido(
    String id, {
    List<PedidoItem>? items,
    String? estadoCocina,
    String? etiqueta,
  }) async {
    final data = await _request(
      'PATCH',
      '/open-orders/$id',
      body: {
        if (items != null) 'items': items.map((item) => item.toJson()).toList(),
        'kitchen_status': ?estadoCocina,
        'label': ?etiqueta,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al editar la cuenta.');
    }
    return PedidoAbierto.fromJson(Map<String, dynamic>.from(data));
  }

  Future<String> eliminarPedido(String id) async {
    final data = await _request('DELETE', '/open-orders/$id');
    if (data is Map && data['mensaje'] != null) {
      return data['mensaje'].toString();
    }
    return 'Cuenta eliminada.';
  }

  /// Cobra una cuenta abierta y la suma al corte del día.
  Future<Map<String, dynamic>> cobrarPedido(
    String id, {
    double? montoRecibido,
  }) async {
    final data = await _request(
      'POST',
      '/open-orders/$id/checkout',
      body: {'monto_recibido': ?montoRecibido},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cobrar la cuenta.');
    }
    return Map<String, dynamic>.from(data);
  }

  // ---------------------------------------------------------------------
  // Respaldo y exportación
  // ---------------------------------------------------------------------
  /// Respaldo completo de la tienda (JSON ya decodificado).
  Future<Map<String, dynamic>> exportarRespaldoJson() async {
    final data = await _request('GET', '/backup/export-json');
    if (data is! Map) {
      throw ApiException(500, 'El respaldo del servidor es inválido.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Exporta una colección en CSV (texto ya listo para Excel).
  Future<String> exportarCsv(String coleccion) async {
    final data = await _request('GET', '/backup/export-csv/$coleccion');
    final texto = data is String ? data : (data?.toString() ?? '');
    // `utf8.decode` descarta el BOM; Excel lo necesita para los acentos.
    return texto.startsWith('\ufeff') ? texto : '\ufeff$texto';
  }

  /// Guarda una copia en la nube (collection `backups`, máximo 7).
  Future<Map<String, dynamic>> guardarSnapshot() async {
    final data = await _request('POST', '/backup/snapshot');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar el respaldo.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Metadatos de los respaldos guardados (sin los datos pesados).
  Future<List<Map<String, dynamic>>> getSnapshots() async {
    final data = await _request('GET', '/backup/snapshots');
    if (data is! List) {
      throw ApiException(500, 'La lista de respaldos es inválida.');
    }
    return data
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  /// Interpreta una frase libre del Modo Ganado (animal, venta o insumo).
  Future<Map<String, dynamic>> parseGanado(String texto) async {
    final data = await _request(
      'POST',
      '/voice/parse-livestock',
      body: {'text': texto},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del asistente.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Interpreta una frase libre del Modo Comida (pedido, platillo o insumo).
  Future<Map<String, dynamic>> parseComida(String texto) async {
    final data = await _request(
      'POST',
      '/voice/parse-food',
      body: {'text': texto},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del asistente.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Convierte una transcripción en datos de producto con Groq (backend).
  Future<Map<String, dynamic>> parseProductoVoz(
    String texto, {
    List<String> categorias = const <String>[],
  }) async {
    final data = await _request(
      'POST',
      '/voice/parse-product',
      body: {
        'text': texto,
        if (categorias.isNotEmpty) 'categories': categorias,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del dictado.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Tipo MIME de audio según la extensión del archivo grabado.
  MediaType _audioMediaType(String nombreArchivo) {
    final extension = nombreArchivo.contains('.')
        ? nombreArchivo.split('.').last.toLowerCase()
        : 'webm';
    return switch (extension) {
      'm4a' || 'mp4' => MediaType('audio', 'mp4'),
      'wav' => MediaType('audio', 'wav'),
      'ogg' => MediaType('audio', 'ogg'),
      'mp3' || 'mpeg' || 'mpga' => MediaType('audio', 'mpeg'),
      _ => MediaType('audio', 'webm'),
    };
  }

  /// Envía un dictado corto a transcribir con Whisper (vía backend).
  Future<String> transcribirAudio(
    List<int> bytes, {
    String? language,
    String nombreArchivo = 'dictado.webm',
  }) async {
    final uri = _uri('/voice/transcribe');
    final headers = _headers(auth: true)..remove('Content-Type');
    final archivo = nombreArchivo.trim().isEmpty
        ? 'dictado.webm'
        : nombreArchivo.trim();

    final request = http.MultipartRequest('POST', uri)..headers.addAll(headers);
    if (language != null && language.isNotEmpty) {
      request.fields['language'] = language;
    }
    // Content-Type explícito: sin él, http manda application/octet-stream y
    // Whisper rechaza el audio con 400 en móviles.
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: archivo,
        contentType: _audioMediaType(archivo),
      ),
    );

    try {
      final streamed = await _client.send(request).timeout(_timeout);
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(_timeout);
      final data = _decode(response);
      if (data is Map && data['text'] != null) {
        return data['text'].toString().trim();
      }
      return '';
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(
        408,
        'El internet está lento. Lo intentamos de nuevo.',
      );
    } on http.ClientException {
      throw ApiException(
        503,
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      );
    } catch (_) {
      throw ApiException(
        503,
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      );
    }
  }

  /// Sube operaciones pendientes del modo offline (idempotente).  /// Sube operaciones pendientes del modo offline (idempotente).
  Future<Map<String, dynamic>> sincronizarLote(
    List<Map<String, dynamic>> operaciones,
  ) async {
    final data = await _request(
      'POST',
      '/sync/batch',
      body: {'operations': operaciones},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al sincronizar.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Configuración regional real de la tienda (idioma, moneda, lada, zona).
  Future<Map<String, dynamic>> getStoreSettings() async {
    final data = await _request('GET', '/stores/settings');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del servidor.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Refresca el giro y la suscripción reales de la tienda desde el backend.
  ///
  /// Al abrir la tienda o recargar, un plan pagado y vigente deja de mostrarse
  /// como modo exploración/solo lectura sin esperar otra petición.
  Future<Map<String, dynamic>> refrescarSuscripcion() async {
    final data = await getStoreSettings();
    await AppSettings.aplicarDelServidor(data);
    final modo = (data['business_mode'] ?? '').toString().trim();
    if (modo.isNotEmpty &&
        const {'retail', 'food', 'livestock', 'hardware'}.contains(modo)) {
      await ApiConfig.setBusinessMode(modo);
    }
    await ApiConfig.actualizarSuscripcion(data);
    return data;
  }

  /// Igual que [refrescarSuscripcion] pero sin interrumpir si no hay red.
  Future<void> refrescarSuscripcionEnSilencio() async {
    try {
      await refrescarSuscripcion();
    } catch (_) {
      // Sin conexión se conserva el último estado conocido.
    }
  }

  /// Guarda la configuración regional en la tienda (solo dueño).
  Future<Map<String, dynamic>> actualizarSettings(
    Map<String, dynamic> cambios,
  ) async {
    final data = await _request('PATCH', '/stores/settings', body: cambios);
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del servidor.');
    }
    return Map<String, dynamic>.from(data);
  }

  /// Modo real guardado en el backend (fuente de verdad).
  Future<String> getModoNegocio() async {
    final data = await _request('GET', '/stores/mode');
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del servidor.');
    }
    return (data['business_mode'] ?? 'retail').toString();
  }

  /// Cambia el modo del negocio vía `PATCH /stores/settings`.
  ///
  /// El backend solo lo permite al Super Admin; dueños y cajeros reciben 403.
  Future<String> cambiarModoNegocio(String modo) async {
    final data = await _request(
      'PATCH',
      '/stores/settings',
      body: {'business_mode': modo},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cambiar el modo.');
    }
    return (data['business_mode'] ?? modo).toString();
  }

  /// Cambia el giro de una tienda desde el panel de Super Admin.
  Future<AdminStore> cambiarModoAdmin(String id, String modo) async {
    final data = await _request(
      'PATCH',
      '/admin/stores/$id/mode',
      body: {'business_mode': modo},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cambiar el modo.');
    }
    return AdminStore.fromJson(Map<String, dynamic>.from(data));
  }

  /// Cambia el país de una tienda desde el panel de Super Admin.
  Future<AdminStore> cambiarPaisAdmin(String id, String country) async {
    final data = await _request(
      'PATCH',
      '/admin/stores/$id/country',
      body: {'country': country.trim().toUpperCase()},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al cambiar el país.');
    }
    return AdminStore.fromJson(Map<String, dynamic>.from(data));
  }

  /// Pide al asistente que interprete un comando de voz/texto.
  Future<AssistantResponse> comandoAsistente(
    String texto, {
    required String modo,
    required List<Map<String, dynamic>> carrito,
  }) async {
    final data = await _request(
      'POST',
      '/assistant/command',
      body: {
        'text': texto,
        'context': {'mode': modo, 'current_cart': carrito},
        'lang': AppSettings.language,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del asistente.');
    }
    return AssistantResponse.fromJson(Map<String, dynamic>.from(data));
  }

  /// Agente conversacional: entiende lenguaje natural, acciones encadenadas
  /// y cálculos. Envía el mensaje recortado y el historial corto para
  /// preguntas de seguimiento.
  Future<AgentReply> agenteConversacional(
    String mensaje, {
    List<Map<String, String>> history = const [],
    String? lang,
  }) async {
    final data = await _request(
      'POST',
      '/voice/agent',
      body: {
        'message': mensaje.trim(),
        'history': history,
        'lang': lang ?? AppSettings.language,
      },
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida del agente.');
    }
    return AgentReply.fromJson(Map<String, dynamic>.from(data));
  }

  /// Compatibilidad: devuelve solo las acciones detectadas.
  Future<List<AgentAction>> agenteVoz(
    String texto, {
    String? lang,
    List<Map<String, String>> history = const [],
  }) async {
    final respuesta = await agenteConversacional(
      texto,
      lang: lang,
      history: history,
    );
    return respuesta.actions;
  }

  /// Guarda el lote editado con un solo viaje al backend.
  Future<({int savedCount, String message})> confirmarAgenteVoz(
    List<AgentAction> acciones,
  ) async {
    final data = await _request(
      'POST',
      '/voice/agent/confirm',
      body: {'actions': acciones.map((a) => a.toJson()).toList()},
    );
    if (data is! Map) {
      throw ApiException(500, 'Respuesta inválida al guardar el lote.');
    }
    return (
      savedCount: (data['saved_count'] as num?)?.toInt() ?? 0,
      message: (data['message'] ?? 'Listo.').toString(),
    );
  }

  Future<ResumenReportes> getResumenReportes() async {
    final data = await _request('GET', '/reportes/resumen');
    if (data is! Map) {
      throw ApiException(
        500,
        'El resumen de ventas tiene un formato inválido.',
      );
    }
    return ResumenReportes.fromJson(Map<String, dynamic>.from(data));
  }

  Future<List<HistoricoItem>> getHistorico({String periodo = 'semanal'}) async {
    final data = await _request(
      'GET',
      '/reportes/historico',
      query: {'periodo': periodo},
    );
    if (data is! Map) {
      throw ApiException(
        500,
        'El histórico de ventas tiene un formato inválido.',
      );
    }
    final elementos = data['elementos'];
    if (elementos is! List) {
      return const <HistoricoItem>[];
    }
    return elementos
        .whereType<Map>()
        .map((item) => HistoricoItem.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }
}
