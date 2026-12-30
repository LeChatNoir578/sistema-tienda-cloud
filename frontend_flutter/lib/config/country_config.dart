import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Nombres de módulos adaptados al país de la tienda.
///
/// Por ejemplo en México el giro retail es "Tienda" y la comida "Comida";
/// en Costa Rica pasa a "Pulpería" y "Soda"; en Guatemala "Abarrotería" y
/// "Comedor". El fiado conserva el nombre en todos los países soportados.
class CountryLabels {
  const CountryLabels({
    required this.store,
    required this.food,
    required this.credit,
  });

  /// Nombre del módulo de tienda / abarrotes (giro `retail`).
  final String store;

  /// Nombre del módulo de comida / restaurante (giro `food`).
  final String food;

  /// Nombre del módulo de fiado / deudores.
  final String credit;

  /// Etiqueta del giro para encabezados, menús y ajustes.
  String forBusinessMode(String mode) => switch (mode) {
    'food' => food,
    'retail' => store,
    'livestock' => 'Ganado / Rancho',
    'hardware' => 'Ferretería',
    _ => store,
  };
}

/// Configuración de un país soportado por la tienda.
class CountryConfig {
  const CountryConfig({
    required this.code,
    required this.name,
    required this.currencyCode,
    required this.currencyName,
    required this.currencySymbol,
    required this.phoneCode,
    required this.timezone,
    required this.labels,
    this.accentColor,
    this.decimals = 2,
    this.animalEmoji = '🦅',
    this.animalName = '',
  });

  /// Código ISO de dos letras (`MX`, `GT`, `SV`, `HN`, `CR`, `PA`, `NI`).
  final String code;

  /// Nombre visible del país.
  final String name;

  /// Código ISO de la moneda (MXN, GTQ, USD, HNL, CRC...).
  final String currencyCode;

  /// Nombre legible de la moneda (ej. Quetzal, Córdoba).
  final String currencyName;

  /// Símbolo de moneda que se muestra en totales y cobros.
  final String currencySymbol;

  /// Etiqueta informativa de la moneda derivada automáticamente del país.
  String get monedaAutomatica =>
      'Moneda automática: $currencySymbol ($currencyName)';

  /// Lada telefónica del país (sin `+`).
  final String phoneCode;

  /// Zona horaria IANA por defecto.
  final String timezone;

  /// Nombres de módulos adaptados al país.
  final CountryLabels labels;

  /// Acento sutil sobre la base oscura crystal-glass. `null` usa el acento
  /// neutral de la app. México conserva exactamente el acento actual.
  final Color? accentColor;

  /// Decimales usados al formatear montos (0 para monedas como PYG).
  final int decimals;

  /// Animal representativo del país (emoji estático, sin animación).
  final String animalEmoji;

  /// Nombre del animal representativo.
  final String animalName;

  /// Orden y país por defecto: México primero.
  static const String defaultCode = 'MX';

  static const Map<String, CountryConfig> countries = <String, CountryConfig>{
    'MX': CountryConfig(
      code: 'MX',
      animalEmoji: '🦅',
      animalName: 'Águila real',
      name: 'México',
      currencyCode: 'MXN',
      currencyName: 'Peso mexicano',
      currencySymbol: r'$',
      phoneCode: '52',
      timezone: 'America/Mexico_City',
      labels: CountryLabels(store: 'Tienda', food: 'Comida', credit: 'Fiado'),
      accentColor: AppColors.cautiousBlue,
    ),
    'GT': CountryConfig(
      code: 'GT',
      animalEmoji: '🦜',
      animalName: 'Quetzal',
      name: 'Guatemala',
      currencyCode: 'GTQ',
      currencyName: 'Quetzal',
      currencySymbol: 'Q',
      phoneCode: '502',
      timezone: 'America/Guatemala',
      labels: CountryLabels(
        store: 'Abarrotería',
        food: 'Comedor',
        credit: 'Fiado',
      ),
      accentColor: Color(0xFF38BDF8),
    ),
    'SV': CountryConfig(
      code: 'SV',
      animalEmoji: '🐦',
      animalName: 'Torogoz',
      name: 'El Salvador',
      currencyCode: 'USD',
      currencyName: 'Dólar estadounidense',
      currencySymbol: r'$',
      phoneCode: '503',
      timezone: 'America/El_Salvador',
      labels: CountryLabels(
        store: 'Tienda',
        food: 'Comedor',
        credit: 'Fiado',
      ),
      accentColor: Color(0xFF60A5FA),
    ),
    'HN': CountryConfig(
      code: 'HN',
      animalEmoji: '🦜',
      animalName: 'Guacamaya roja',
      name: 'Honduras',
      currencyCode: 'HNL',
      currencyName: 'Lempira',
      currencySymbol: 'L',
      phoneCode: '504',
      timezone: 'America/Tegucigalpa',
      labels: CountryLabels(
        store: 'Pulpería',
        food: 'Comedor',
        credit: 'Fiado',
      ),
      accentColor: Color(0xFF2DD4BF),
    ),
    'CR': CountryConfig(
      code: 'CR',
      animalEmoji: '🦥',
      animalName: 'Perezoso',
      name: 'Costa Rica',
      currencyCode: 'CRC',
      currencyName: 'Colón costarricense',
      currencySymbol: '₡',
      phoneCode: '506',
      timezone: 'America/Costa_Rica',
      labels: CountryLabels(
        store: 'Pulpería',
        food: 'Soda',
        credit: 'Fiado',
      ),
      accentColor: Color(0xFFFB7185),
    ),
    'PA': CountryConfig(
      code: 'PA',
      animalEmoji: '🦅',
      animalName: 'Águila harpía',
      name: 'Panamá',
      currencyCode: 'USD',
      currencyName: 'Balboa / Dólar',
      currencySymbol: r'$',
      phoneCode: '507',
      timezone: 'America/Panama',
      labels: CountryLabels(store: 'Tienda', food: 'Fonda', credit: 'Fiado'),
      accentColor: Color(0xFFFBBF24),
    ),
    'NI': CountryConfig(
      code: 'NI',
      animalEmoji: '🐦',
      animalName: 'Guardabarranco',
      name: 'Nicaragua',
      currencyCode: 'NIO',
      currencyName: 'Córdoba',
      currencySymbol: r'C$',
      phoneCode: '505',
      timezone: 'America/Managua',
      labels: CountryLabels(
        store: 'Pulpería',
        food: 'Comedor',
        credit: 'Fiado',
      ),
      accentColor: Color(0xFF818CF8),
    ),
    'BO': CountryConfig(
      code: 'BO',
      animalEmoji: '🦙',
      animalName: 'Llama',
      name: 'Bolivia',
      currencyCode: 'BOB',
      currencyName: 'Boliviano',
      currencySymbol: 'Bs.',
      phoneCode: '591',
      timezone: 'America/La_Paz',
      labels: CountryLabels(store: 'Tienda', food: 'Comida', credit: 'Fiado'),
      accentColor: Color(0xFF34D399),
      decimals: 2,
    ),
    'PY': CountryConfig(
      code: 'PY',
      animalEmoji: '🐆',
      animalName: 'Yaguareté',
      name: 'Paraguay',
      currencyCode: 'PYG',
      currencyName: 'Guaraní paraguayo',
      currencySymbol: '₲',
      phoneCode: '595',
      timezone: 'America/Asuncion',
      labels: CountryLabels(store: 'Tienda', food: 'Comida', credit: 'Fiado'),
      accentColor: Color(0xFFF472B6),
      decimals: 0,
    ),
  };

  /// Códigos soportados en el orden en que se muestran en la interfaz.
  static List<String> get codes => countries.keys.toList(growable: false);

  /// Países en orden de presentación.
  static List<CountryConfig> get all => countries.values.toList(growable: false);

  /// `true` si el código corresponde a uno de los países configurables.
  static bool isSupported(String? code) {
    final normalizado = (code ?? '').trim().toUpperCase();
    return countries.containsKey(normalizado);
  }

  /// Configuración del país; cualquier código ausente o desconocido cae a MX.
  static CountryConfig byCode(String? code) {
    final normalizado = (code ?? '').trim().toUpperCase();
    return countries[normalizado] ?? countries[defaultCode]!;
  }

  /// Alias de [byCode] para lecturas más expresivas.
  static CountryConfig of(String? code) => byCode(code);
}

/// Mapa central de países soportados (código ISO → configuración).
const Map<String, CountryConfig> countryConfigs = CountryConfig.countries;

/// Atajo para obtener la configuración de un país por su código ISO.
CountryConfig countryConfigFor(String? code) => CountryConfig.byCode(code);
