import 'package:flutter/foundation.dart' show ValueNotifier, kReleaseMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/anaqueles_cache.dart';
import '../services/category_service.dart';
import '../services/empleados_cache.dart';
import '../services/productos_cache.dart';
import 'app_settings.dart';
import 'country_config.dart';

/// Configuración persistente de la app: URL base de la API y sesión JWT.
///
/// La URL del backend se fija al compilar:
/// `flutter build web --dart-define=API_BASE_URL=https://mi-api.onrender.com`.
/// En builds release sin `dart-define` se usa la API de producción; en debug
/// se usa localhost para desarrollo.
class ApiConfig {
  ApiConfig._();

  static const String _tokenKey = 'access_token';
  static const String _tiendaKey = 'tienda_nombre';
  static const String _usuarioKey = 'usuario_recordado';
  static const String _roleKey = 'user_role';
  static const String _employeeKey = 'employee_name';
  static const String _modeKey = 'business_mode';
  static const String _storeKey = 'store_id';
  static const String _subStatusKey = 'subscription_status';
  static const String _subLimitKey = 'free_item_limit';
  static const String _subExpiresKey = 'subscription_expires_at';
  static const String _subCountKey = 'subscription_record_count';

  /// Cachés legadas de productos que pudieran haber quedado en el dispositivo.
  static const List<String> _prefijosCacheProductos = <String>[
    'productos_cache',
    'products_cache',
    'cached_productos',
    'cached_products',
  ];

  /// Limpia categorías/productos en memoria y en disco antes de cargar otra
  /// tienda o giro, para que nunca se mezclen datos entre perfiles.
  static Future<void> limpiarCachesDeContexto() => _limpiarCachesContexto();

  static Future<void> _limpiarCachesContexto() async {
    await CategoryService.instance.limpiarTodo();
    ProductosCache.limpiarMemoria();
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys().toList()) {
        if (_prefijosCacheProductos.any(key.startsWith)) {
          await prefs.remove(key);
        }
      }
    } catch (_) {
      // Nada que limpiar si el almacenamiento no está disponible.
    }
  }

  static const String _envBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );

  static const String produccionBaseUrl =
      'https://sistema-tienda-api-q4v7.onrender.com';

  /// URL fija del servicio HTTP (sin configuración manual en el login).
  static String get defaultBaseUrl {
    if (_envBaseUrl.isNotEmpty) {
      return _envBaseUrl;
    }
    return kReleaseMode ? produccionBaseUrl : 'http://localhost:8000';
  }

  static final String _baseUrl = defaultBaseUrl;
  static String? _token;
  static String? _tienda;
  static String? _role;
  static String? _employeeName;
  static String _businessMode = 'retail';
  static String? _previewBusinessMode;
  static String? _storeId;
  static String _subscriptionStatus = 'lifetime';
  static int _freeItemLimit = 10;
  static DateTime? _subscriptionExpiresAt;
  static int _subscriptionRecordCount = 0;

  /// Avisa cuando cambia el modo de negocio (para re-tematizar al instante).
  static final ValueNotifier<int> modeRevision = ValueNotifier<int>(0);
  static String _usuario = '';

  static String get baseUrl => _baseUrl;
  static String? get token => _token;
  static String? get tienda => _tienda;

  /// Último usuario que inició sesión (para prellenar el login).
  static String get usuarioGuardado => _usuario;

  /// Rol de la sesión actual: 'owner' o 'cashier'.
  static String get role => _role ?? 'owner';
  static bool get isOwner => role == 'owner';
  static bool get isCashier => role == 'cashier';
  static bool get isSuperAdmin => role == 'superadmin' || role == 'super_admin';

  /// Nombre visible de quien está en turno ("Dueño" o el cajero).
  static String get employeeName => _employeeName ?? 'Dueño';

  /// Nombre a mostrar: MaLife si la tienda no tiene uno personalizado.
  static String get nombreVisible {
    final nombre = (tienda ?? '').trim();
    if (nombre.isEmpty || nombre.toLowerCase() == 'mi tienda') {
      return 'MaLife';
    }
    return nombre;
  }

  /// Tienda autenticada (para separar cachés y colas por negocio).
  static String? get storeId => _storeId;

  // ------------------------------ Suscripción ------------------------------
  static String get subscriptionStatus => _subscriptionStatus;
  static int get freeItemLimit => _freeItemLimit;
  static DateTime? get subscriptionExpiresAt => _subscriptionExpiresAt;
  static int get subscriptionRecordCount => _subscriptionRecordCount;
  static bool get esSoloLectura =>
      _subscriptionStatus == 'preview' || _subscriptionStatus == 'expired';
  static bool get esPreview => _subscriptionStatus == 'preview';
  static bool get esVitalicio => _subscriptionStatus == 'lifetime';

  static int get registrosRestantes {
    final restantes = _freeItemLimit - _subscriptionRecordCount;
    return restantes < 0 ? 0 : restantes;
  }

  /// Días de calendario hasta el vencimiento (0 = vence hoy).
  static int? get diasParaVencer {
    final expira = _subscriptionExpiresAt;
    if (expira == null) return null;
    final fecha = DateTime(expira.year, expira.month, expira.day);
    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    return fecha.difference(hoy).inDays;
  }

  /// Plan activo en sus últimos 3 días: avisa sin bloquear.
  /// Una cuenta vitalicia nunca muestra alertas de cobro.
  static bool get porVencer {
    if (_subscriptionStatus == 'lifetime') return false;
    if (_subscriptionStatus != 'active') return false;
    final dias = diasParaVencer;
    return dias != null && dias >= 0 && dias <= 3;
  }

  static String _estadoValido(dynamic valor) {
    final estado = (valor ?? '').toString().trim().toLowerCase();
    // "trial" era el esquema anterior; el backend lo migra a lifetime.
    if (estado == 'trial') return 'lifetime';
    return const {'preview', 'active', 'expired', 'lifetime'}.contains(estado)
        ? estado
        : 'lifetime';
  }

  /// Aplica los campos de suscripción que vengan del servidor y los guarda.
  static Future<void> actualizarSuscripcion(Map<String, dynamic> data) async {
    var cambio = false;
    if (data.containsKey('subscription_status')) {
      final estado = _estadoValido(data['subscription_status']);
      if (estado != _subscriptionStatus) {
        _subscriptionStatus = estado;
        cambio = true;
      }
    }
    if (data.containsKey('free_item_limit')) {
      final limite = (data['free_item_limit'] as num?)?.toInt();
      if (limite != null && limite >= 0) _freeItemLimit = limite;
    }
    if (_subscriptionStatus == 'lifetime') {
      // Una cuenta vitalicia nunca guarda fecha de vencimiento ni alertas.
      if (_subscriptionExpiresAt != null) {
        _subscriptionExpiresAt = null;
        cambio = true;
      }
    } else if (data.containsKey('subscription_expires_at')) {
      final nueva = DateTime.tryParse(
        (data['subscription_expires_at'] ?? '').toString(),
      )?.toLocal();
      if (nueva != _subscriptionExpiresAt) {
        _subscriptionExpiresAt = nueva;
        cambio = true;
      }
    }
    if (data.containsKey('subscription_record_count')) {
      final total = (data['subscription_record_count'] as num?)?.toInt();
      if (total != null && total >= 0) _subscriptionRecordCount = total;
    }
    if (cambio) modeRevision.value += 1;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_subStatusKey, _subscriptionStatus);
      await prefs.setInt(_subLimitKey, _freeItemLimit);
      await prefs.setInt(_subCountKey, _subscriptionRecordCount);
      if (_subscriptionExpiresAt == null) {
        await prefs.remove(_subExpiresKey);
      } else {
        await prefs.setString(
          _subExpiresKey,
          _subscriptionExpiresAt!.toUtc().toIso8601String(),
        );
      }
    } catch (_) {
      // Queda en memoria aunque falle la persistencia.
    }
  }

  /// El backend confirmó un estado de solo lectura (preview o expired).
  static void marcarEstadoSoloLectura(String estado) {
    // El estado vitalicio es terminal: nunca se degrada a solo lectura.
    if (_subscriptionStatus == 'lifetime') return;
    final valido = _estadoValido(estado);
    if (valido != 'preview' && valido != 'expired') return;
    if (_subscriptionStatus == valido) return;
    _subscriptionStatus = valido;
    modeRevision.value += 1;
  }

  /// El backend confirmó que el plan venció: sólo lectura inmediata.
  static void marcarSuscripcionVencida() => marcarEstadoSoloLectura('expired');

  /// El backend confirmó el límite de prueba alcanzado.
  static void marcarLimitePrueba() {
    if (_subscriptionRecordCount >= _freeItemLimit) return;
    _subscriptionRecordCount = _freeItemLimit;
    modeRevision.value += 1;
  }

  /// Modo real del negocio guardado en la sesión (nunca lo altera la vista
  /// previa): retail, food, livestock o hardware.
  static String get businessMode => _businessMode;

  /// Modo elegido para probar pantallas de otro giro (sólo superadmin).
  /// Vive en memoria: jamás se guarda en almacenamiento local.
  static String? get previewBusinessMode => _previewBusinessMode;
  static bool get enVistaPrevia => _previewBusinessMode != null;

  /// Modo que debe usar la interfaz: la vista previa manda sobre el real.
  static String get effectiveBusinessMode =>
      _previewBusinessMode ?? _businessMode;

  static String get previewModeLabel => CountryConfig.byCode(
    AppSettings.country,
  ).labels.forBusinessMode(_previewBusinessMode ?? _businessMode);

  static bool get esModoComida => effectiveBusinessMode == 'food';

  /// Empleados no se muestra en Ganado (sí en retail, food y hardware).
  static bool get empleadosDisponibles => effectiveBusinessMode != 'livestock';

  /// Proveedores se muestra en retail, food y hardware; oculto en Ganado.
  static bool get proveedoresDisponibles =>
      effectiveBusinessMode != 'livestock';

  /// Activa o limpia la vista previa; sólo un superadmin puede activarla.
  static Future<void> setPreviewBusinessMode(String? modo) async {
    final limpio = (modo ?? '').trim();
    final nuevo =
        const {'retail', 'food', 'livestock', 'hardware'}.contains(limpio)
        ? limpio
        : null;
    if (nuevo != null && !isSuperAdmin) return;
    if (_previewBusinessMode == nuevo) return;
    _previewBusinessMode = nuevo;
    modeRevision.value += 1;
    // Cambiar de giro (vista previa) invalida categorías/productos en caché.
    await _limpiarCachesContexto();
  }

  /// `true` si hay una sesión guardada: la app entra directo al panel.
  static bool get isAuthenticated => (_token ?? '').isNotEmpty;

  /// URL del prefijo `/api/v1`, sin barras duplicadas ni sufijos repetidos.
  static String get apiBaseUrl {
    final clean = _baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) {
      return '${defaultBaseUrl.trim().replaceAll(RegExp(r'/+$'), '')}/api/v1';
    }
    return clean.endsWith('/api/v1') ? clean : '$clean/api/v1';
  }

  /// Carga la sesión guardada. Nunca lanza por un fallo de storage.
  static Future<void> load() async {
    // La vista previa vive sólo en memoria: al recargar se vuelve al giro real.
    _previewBusinessMode = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      _token = prefs.getString(_tokenKey);
      _tienda = prefs.getString(_tiendaKey);
      _usuario = prefs.getString(_usuarioKey) ?? '';
      _role = prefs.getString(_roleKey);
      _employeeName = prefs.getString(_employeeKey);
      _businessMode = prefs.getString(_modeKey) ?? 'retail';
      _storeId = prefs.getString(_storeKey);
      _subscriptionStatus = _estadoValido(prefs.getString(_subStatusKey));
      _freeItemLimit = prefs.getInt(_subLimitKey) ?? 10;
      _subscriptionExpiresAt = DateTime.tryParse(
        prefs.getString(_subExpiresKey) ?? '',
      )?.toLocal();
      _subscriptionRecordCount = prefs.getInt(_subCountKey) ?? 0;
    } catch (_) {
      // Si el almacenamiento no está disponible se usan los valores por defecto.
    }
  }

  /// Cambia el modo de negocio en memoria y en el dispositivo.
  static Future<void> setBusinessMode(String modo) async {
    final anterior = _businessMode;
    final cambio = anterior != modo;
    _businessMode = modo;
    // Un cambio real de giro invalida la vista previa.
    if (cambio) _previewBusinessMode = null;
    if (cambio) {
      modeRevision.value += 1;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_modeKey, modo);
      if (cambio) {
        // Limpia cachés locales del modo anterior (sin tocar la cola offline,
        // que ya está aislada por tienda y modo).
        final store = _storeId ?? 'anon';
        final prefijoViejo = 'cached_${store}_$anterior';
        for (final clave in prefs.getKeys().toList()) {
          if (clave == prefijoViejo || clave.startsWith('${prefijoViejo}_')) {
            await prefs.remove(clave);
          }
        }
        // Al cambiar de giro no deben quedar empleados, anaqueles ni
        // categorías/productos del giro anterior.
        await EmpleadosCache.limpiarTodo();
        await AnaquelesCache.limpiarTodo();
        await _limpiarCachesContexto();
      }
    } catch (_) {
      // Queda en memoria aunque falle la persistencia.
    }
  }

  /// Recuerda el usuario para la próxima vez (nunca la contraseña).
  static Future<void> recordarUsuario(String usuario) async {
    final limpio = usuario.trim();
    if (limpio.isEmpty) {
      return;
    }
    _usuario = limpio;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_usuarioKey, limpio);
    } catch (_) {
      // Queda en memoria aunque falle la persistencia.
    }
  }

  static Future<void> saveSession({
    required String token,
    required String tienda,
    String? role,
    String? employeeName,
    String? businessMode,
    String? storeId,
    String? subscriptionStatus,
    int? freeItemLimit,
    DateTime? subscriptionExpiresAt,
    int? subscriptionRecordCount,
  }) async {
    // Cada inicio de sesión/nuevo negocio parte sin datos residuales.
    final habiaPreview = _previewBusinessMode != null;
    await EmpleadosCache.limpiarTodo();
    await AnaquelesCache.limpiarTodo();
    await _limpiarCachesContexto();
    _previewBusinessMode = null;
    if (habiaPreview) modeRevision.value += 1;
    if (subscriptionStatus != null) {
      _subscriptionStatus = _estadoValido(subscriptionStatus);
      _freeItemLimit = freeItemLimit ?? 10;
      _subscriptionRecordCount = subscriptionRecordCount ?? 0;
      _subscriptionExpiresAt = _subscriptionStatus == 'lifetime'
          ? null
          : subscriptionExpiresAt;
    }
    _token = token;
    _tienda = tienda;
    if (role != null) _role = role;
    if (employeeName != null) _employeeName = employeeName;
    if (storeId != null && storeId.isNotEmpty) {
      _storeId = storeId;
    }
    if (businessMode != null && businessMode.isNotEmpty) {
      if (_businessMode != businessMode) {
        modeRevision.value += 1;
      }
      _businessMode = businessMode;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, token);
      await prefs.setString(_tiendaKey, tienda);
      if (role != null) await prefs.setString(_roleKey, role);
      if (employeeName != null) {
        await prefs.setString(_employeeKey, employeeName);
      }
      if (businessMode != null && businessMode.isNotEmpty) {
        await prefs.setString(_modeKey, businessMode);
      }
      if (storeId != null && storeId.isNotEmpty) {
        await prefs.setString(_storeKey, storeId);
      }
      await prefs.setString(_subStatusKey, _subscriptionStatus);
      await prefs.setInt(_subLimitKey, _freeItemLimit);
      await prefs.setInt(_subCountKey, _subscriptionRecordCount);
      if (_subscriptionExpiresAt == null) {
        await prefs.remove(_subExpiresKey);
      } else {
        await prefs.setString(
          _subExpiresKey,
          _subscriptionExpiresAt!.toUtc().toIso8601String(),
        );
      }
    } catch (_) {
      // La sesión queda en memoria aunque falle la persistencia.
    }
  }

  /// Borra la sesión; el usuario recordado se conserva para prellenar.
  static Future<void> clearSession() async {
    await EmpleadosCache.limpiarTodo();
    await AnaquelesCache.limpiarTodo();
    await _limpiarCachesContexto();
    _token = null;
    _tienda = null;
    _role = null;
    _employeeName = null;
    _storeId = null;
    if (_previewBusinessMode != null || _businessMode != 'retail') {
      modeRevision.value += 1;
    }
    _previewBusinessMode = null;
    _businessMode = 'retail';
    _subscriptionStatus = 'lifetime';
    _freeItemLimit = 10;
    _subscriptionExpiresAt = null;
    _subscriptionRecordCount = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
      await prefs.remove(_tiendaKey);
      await prefs.remove(_roleKey);
      await prefs.remove(_employeeKey);
      await prefs.remove(_modeKey);
      await prefs.remove(_storeKey);
      await prefs.remove(_subStatusKey);
      await prefs.remove(_subLimitKey);
      await prefs.remove(_subExpiresKey);
      await prefs.remove(_subCountKey);
    } catch (_) {
      // Nada que limpiar si el storage no está disponible.
    }
  }
}
