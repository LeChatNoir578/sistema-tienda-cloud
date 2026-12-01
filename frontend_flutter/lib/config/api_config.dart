import 'package:shared_preferences/shared_preferences.dart';

/// Configuración persistente de la app: URL base de la API y sesión JWT.
///
/// La URL se puede definir al compilar con:
/// `flutter build web --dart-define=API_BASE_URL=https://mi-api.onrender.com`
/// o editarla desde la pantalla de login (se guarda en SharedPreferences).
class ApiConfig {
  ApiConfig._();

  static const String _baseUrlKey = 'api_base_url';
  static const String _tokenKey = 'access_token';
  static const String _tiendaKey = 'tienda_nombre';

  static const String defaultBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://localhost:8000',
  );

  static String _baseUrl = defaultBaseUrl;
  static String? _token;
  static String? _tienda;

  static String get baseUrl => _baseUrl;
  static String? get token => _token;
  static String? get tienda => _tienda;
  static bool get isAuthenticated => (_token ?? '').isNotEmpty;

  /// URL del prefijo `/api/v1`, sin barras duplicadas ni sufijos repetidos.
  static String get apiBaseUrl {
    final clean = _baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) {
      return 'http://localhost:8000/api/v1';
    }
    return clean.endsWith('/api/v1') ? clean : '$clean/api/v1';
  }

  /// Carga la URL y la sesión guardadas. Nunca lanza por un fallo de storage.
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedUrl = prefs.getString(_baseUrlKey);
      if (storedUrl != null && storedUrl.trim().isNotEmpty) {
        _baseUrl = normalizeBaseUrl(storedUrl);
      }
      _token = prefs.getString(_tokenKey);
      _tienda = prefs.getString(_tiendaKey);
    } catch (_) {
      // Si el almacenamiento no está disponible se usan los valores por defecto.
    }
  }

  /// Guarda la URL base normalizada y la devuelve.
  static Future<String> saveBaseUrl(String value) async {
    final normalized = normalizeBaseUrl(value);
    _baseUrl = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_baseUrlKey, normalized);
    } catch (_) {
      // La app sigue funcionando con el valor en memoria.
    }
    return normalized;
  }

  static Future<void> saveSession({
    required String token,
    required String tienda,
  }) async {
    _token = token;
    _tienda = tienda;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, token);
      await prefs.setString(_tiendaKey, tienda);
    } catch (_) {
      // La sesión queda en memoria aunque falle la persistencia.
    }
  }

  static Future<void> clearSession() async {
    _token = null;
    _tienda = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
      await prefs.remove(_tiendaKey);
    } catch (_) {
      // Nada que limpiar si el storage no está disponible.
    }
  }

  /// Añade `https://` si falta el esquema y elimina barras finales.
  static String normalizeBaseUrl(String value) {
    var clean = value.trim();
    if (clean.isEmpty) {
      return defaultBaseUrl;
    }
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
      clean = 'https://$clean';
    }
    clean = clean.replaceAll(RegExp(r'/+$'), '');
    return clean;
  }
}
