import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';

/// Preferencias del dispositivo: idioma y región (moneda, lada, zona horaria).
///
/// Un único [ValueNotifier] reconstruye la app al cambiar, sin recargar datos.
class AppSettings {
  AppSettings._();

  static const String _prefsKey = 'app_settings_v1';

  /// Se incrementa cuando cambia idioma o región.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static String language = 'es';
  static String currencyCode = 'MXN';
  static String currencySymbol = r'$';
  static String countryPhoneCode = '52';
  static String timezone = 'America/Mexico_City';

  static bool get esRtl => language == 'ur';

  static TextDirection get direccion =>
      esRtl ? TextDirection.rtl : TextDirection.ltr;

  /// Traduce una clave al idioma actual.
  static String t(String key) => AppStrings.of(key, language);

  /// Traduce un mensaje libre (alertas) por texto exacto o prefijo.
  ///
  /// Si no hay traducción devuelve el texto original (español).
  static String traducirLibre(String texto) {
    if (language == 'es' || texto.trim().isEmpty) {
      return texto;
    }
    final exacto = AppStrings.alertas[texto];
    if (exacto != null) {
      return exacto[language] ?? texto;
    }
    for (final entrada in AppStrings.alertaPrefijos.entries) {
      if (texto.startsWith(entrada.key)) {
        final traducido = entrada.value[language] ?? entrada.key;
        return traducido + texto.substring(entrada.key.length);
      }
    }
    return texto;
  }

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        language = (data['language'] ?? language).toString();
        currencyCode = (data['currency_code'] ?? currencyCode).toString();
        currencySymbol = (data['currency_symbol'] ?? currencySymbol).toString();
        countryPhoneCode = (data['country_phone_code'] ?? countryPhoneCode)
            .toString();
        timezone = (data['timezone'] ?? timezone).toString();
      }
    } catch (_) {
      // Sin storage se usan los valores por defecto.
    }
    revision.value += 1;
  }

  static Future<void> configure({
    String? language,
    String? currencyCode,
    String? currencySymbol,
    String? countryPhoneCode,
    String? timezone,
  }) async {
    if (language != null) AppSettings.language = language;
    if (currencyCode != null) AppSettings.currencyCode = currencyCode;
    if (currencySymbol != null) AppSettings.currencySymbol = currencySymbol;
    if (countryPhoneCode != null) {
      AppSettings.countryPhoneCode = countryPhoneCode;
    }
    if (timezone != null) AppSettings.timezone = timezone;
    revision.value += 1;
    await _persistir();
  }

  /// Aplica un preset de país (no cambia el idioma elegido).
  static Future<void> aplicarPais(String pais) async {
    switch (pais) {
      case 'PK':
        await configure(
          currencyCode: 'PKR',
          currencySymbol: 'Rs',
          countryPhoneCode: '92',
          timezone: 'Asia/Karachi',
        );
      case 'US':
        await configure(
          currencyCode: 'USD',
          currencySymbol: r'$',
          countryPhoneCode: '1',
        );
      default:
        await configure(
          currencyCode: 'MXN',
          currencySymbol: r'$',
          countryPhoneCode: '52',
          timezone: 'America/Mexico_City',
        );
    }
  }

  /// Sincroniza con el backend al iniciar sesión o reanudarla.
  static Future<void> aplicarDelServidor(Map<String, dynamic> data) async {
    await configure(
      language: data['language']?.toString(),
      currencyCode: data['currency_code']?.toString(),
      currencySymbol: data['currency_symbol']?.toString(),
      countryPhoneCode: data['country_phone_code']?.toString(),
      timezone: data['timezone']?.toString(),
    );
  }

  /// Prefija la lada del país a un número local (limpia ceros iniciales).
  static String telefonoCompleto(String? numero) {
    var limpio = (numero ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (limpio.isEmpty) {
      return '';
    }
    while (limpio.startsWith('0')) {
      limpio = limpio.substring(1);
    }
    if (countryPhonePhoneStartsWith(limpio)) {
      return limpio;
    }
    return '$countryPhoneCode$limpio';
  }

  static bool countryPhonePhoneStartsWith(String numero) {
    return countryPhoneCode.isNotEmpty && numero.startsWith(countryPhoneCode);
  }

  static Future<void> _persistir() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({
          'language': language,
          'currency_code': currencyCode,
          'currency_symbol': currencySymbol,
          'country_phone_code': countryPhoneCode,
          'timezone': timezone,
        }),
      );
    } catch (_) {
      // Queda en memoria aunque falle la persistencia.
    }
  }
}
