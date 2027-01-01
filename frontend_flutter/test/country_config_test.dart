import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/app_settings.dart';
import 'package:sistema_tienda_cloud/config/country_config.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/utils/cambiar_modo.dart';
import 'package:sistema_tienda_cloud/utils/formatters.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AppSettings.configure(
      language: 'es',
      country: 'MX',
      currencyCode: 'MXN',
      currencySymbol: r'$',
      countryPhoneCode: '52',
      timezone: 'America/Mexico_City',
    );
  });

  test('mapa central contiene los países soportados con moneda y etiquetas', () {
    expect(
      CountryConfig.codes,
      ['MX', 'GT', 'SV', 'HN', 'CR', 'PA', 'NI', 'BO', 'PY'],
    );
    expect(countryConfigs['MX']!.currencySymbol, r'$');
    expect(countryConfigs['GT']!.currencySymbol, 'Q');
    expect(countryConfigs['SV']!.currencySymbol, r'$');
    expect(countryConfigs['HN']!.currencySymbol, 'L');
    expect(countryConfigs['CR']!.currencySymbol, '₡');
    expect(countryConfigs['PA']!.currencySymbol, r'$');
    expect(countryConfigs['NI']!.currencySymbol, r'C$');

    expect(CountryConfig.of('MX').currencyName, 'Peso mexicano');
    expect(CountryConfig.of('GT').currencyName, 'Quetzal');
    expect(CountryConfig.of('SV').currencyName, 'Dólar estadounidense');
    expect(CountryConfig.of('HN').currencyName, 'Lempira');
    expect(CountryConfig.of('CR').currencyName, 'Colón costarricense');
    expect(CountryConfig.of('PA').currencyName, 'Balboa / Dólar');
    expect(CountryConfig.of('NI').currencyName, 'Córdoba');
    expect(
      CountryConfig.of('GT').monedaAutomatica,
      'Moneda automática: Q (Quetzal)',
    );
    expect(
      CountryConfig.of('NI').monedaAutomatica,
      r'Moneda automática: C$ (Córdoba)',
    );

    expect(CountryConfig.of('MX').labels.store, 'Tienda');
    expect(CountryConfig.of('MX').labels.food, 'Comida');
    expect(CountryConfig.of('CR').labels.store, 'Pulpería');
    expect(CountryConfig.of('CR').labels.food, 'Soda');
    expect(CountryConfig.of('GT').labels.store, 'Abarrotería');
    expect(CountryConfig.of('GT').labels.food, 'Comedor');
    expect(CountryConfig.of('SV').labels.food, 'Comedor');
    expect(CountryConfig.of('HN').labels.store, 'Pulpería');
    expect(CountryConfig.of('HN').labels.food, 'Comedor');
    expect(CountryConfig.of('PA').labels.store, 'Tienda');
    expect(CountryConfig.of('PA').labels.food, 'Fonda');
    expect(CountryConfig.of('NI').name, 'Nicaragua');
    expect(CountryConfig.of('NI').labels.store, 'Pulpería');
    expect(CountryConfig.of('NI').labels.food, 'Comedor');
    for (final config in CountryConfig.all) {
      expect(config.labels.credit, 'Fiado');
    }
    expect(CountryConfig.of('MX').accentColor, const Color(0xFFD6DEE5));
    expect(CountryConfig.of('GT').accentColor, const Color(0xFF38BDF8));
    expect(CountryConfig.of('SV').accentColor, const Color(0xFF60A5FA));
    expect(CountryConfig.of('HN').accentColor, const Color(0xFF2DD4BF));
    expect(CountryConfig.of('CR').accentColor, const Color(0xFFFB7185));
    expect(CountryConfig.of('PA').accentColor, const Color(0xFFFBBF24));
    expect(CountryConfig.of('NI').accentColor, const Color(0xFF818CF8));
  });

  test('MX conserva apariencia, moneda y etiquetas por defecto', () async {
    expect(AppSettings.country, 'MX');
    expect(formatMoney(1250), r'$1,250.00');
    expect(modoNombre('retail'), 'Tienda');
    expect(modoNombre('food'), 'Comida');
    expect(modoNombre('livestock'), 'Ganado / Rancho');
    expect(modoNombre('hardware'), 'Ferretería');
    // MX conserva exactamente el acento neutral actual en toda la UI.
    expect(AppTheme.countryAccent, const Color(0xFFD6DEE5));
    expect(AppTheme.sand, const Color(0xFFD6DEE5));
    expect(AppTheme.accent, const Color(0xFFD6DEE5));
    expect(AppTheme.sandLight, const Color(0xFFD6DEE5));
  });

  test('cambiar país actualiza moneda, lada, zona y etiquetas', () async {
    await AppSettings.aplicarPais('CR');
    expect(AppSettings.country, 'CR');
    expect(AppSettings.currencyCode, 'CRC');
    expect(AppSettings.currencySymbol, '₡');
    expect(AppSettings.countryPhoneCode, '506');
    expect(AppSettings.timezone, 'America/Costa_Rica');
    expect(formatMoney(1250), '₡1,250.00');
    expect(modoNombre('retail'), 'Pulpería');
    expect(modoNombre('food'), 'Soda');
    expect(AppTheme.sand, const Color(0xFFFB7185));
    expect(AppTheme.accent, const Color(0xFFFB7185));

    await AppSettings.aplicarPais('GT');
    expect(formatMoney(100), 'Q100.00');
    expect(modoNombre('retail'), 'Abarrotería');
    expect(modoNombre('food'), 'Comedor');
    expect(AppTheme.sand, const Color(0xFF38BDF8));

    await AppSettings.aplicarPais('SV');
    expect(modoNombre('retail'), 'Tienda');
    expect(modoNombre('food'), 'Comedor');
    expect(AppTheme.sand, const Color(0xFF60A5FA));

    await AppSettings.aplicarPais('HN');
    expect(formatMoney(100), 'L100.00');
    expect(modoNombre('retail'), 'Pulpería');
    expect(modoNombre('food'), 'Comedor');
    expect(AppTheme.sand, const Color(0xFF2DD4BF));

    await AppSettings.aplicarPais('PA');
    expect(formatMoney(100), r'$100.00');
    expect(modoNombre('retail'), 'Tienda');
    expect(modoNombre('food'), 'Fonda');
    expect(AppTheme.sand, const Color(0xFFFBBF24));

    await AppSettings.aplicarPais('NI');
    expect(AppSettings.country, 'NI');
    expect(AppSettings.currencyCode, 'NIO');
    expect(AppSettings.currencySymbol, r'C$');
    expect(AppSettings.countryPhoneCode, '505');
    expect(AppSettings.timezone, 'America/Managua');
    expect(formatMoney(100), r'C$ 100.00');
    expect(modoNombre('retail'), 'Pulpería');
    expect(modoNombre('food'), 'Comedor');
    expect(AppTheme.sand, const Color(0xFF818CF8));
  });

  test('configuración del servidor aplica country y persiste', () async {
    await AppSettings.aplicarDelServidor({
      'language': 'es',
      'country': 'sv',
      'currency_code': 'USD',
      'currency_symbol': r'$',
      'country_phone_code': '503',
      'timezone': 'America/El_Salvador',
    });
    expect(AppSettings.country, 'SV');
    expect(AppSettings.currencySymbol, r'$');
    expect(modoNombre('retail'), 'Tienda');
    expect(modoNombre('food'), 'Comedor');

    AppSettings.country = 'MX';
    await AppSettings.load();
    expect(AppSettings.country, 'SV');
  });

  test('documento/país desconocido cae a MX sin romper la app', () {
    expect(CountryConfig.byCode('XX').code, 'MX');
    expect(CountryConfig.byCode(null).code, 'MX');
  });
}
