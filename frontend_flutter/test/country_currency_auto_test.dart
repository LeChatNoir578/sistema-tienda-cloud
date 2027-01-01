import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/app_settings.dart';
import 'package:sistema_tienda_cloud/config/country_config.dart';
import 'package:sistema_tienda_cloud/dialogs/idioma_region_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/register_business_dialog.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';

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

  test('etiqueta de moneda automática por país', () {
    expect(
      CountryConfig.of('MX').monedaAutomatica,
      r'Moneda automática: $ (Peso mexicano)',
    );
    expect(
      CountryConfig.of('GT').monedaAutomatica,
      'Moneda automática: Q (Quetzal)',
    );
    expect(
      CountryConfig.of('HN').monedaAutomatica,
      'Moneda automática: L (Lempira)',
    );
    expect(
      CountryConfig.of('CR').monedaAutomatica,
      'Moneda automática: ₡ (Colón costarricense)',
    );
    expect(
      CountryConfig.of('PA').monedaAutomatica,
      r'Moneda automática: $ (Balboa / Dólar)',
    );
    expect(
      CountryConfig.of('NI').monedaAutomatica,
      r'Moneda automática: C$ (Córdoba)',
    );
  });

  testWidgets('registro: un solo país actualiza moneda, vocabulario y envío', (
    tester,
  ) async {
    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/auth/register')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        final country = CountryConfig.byCode(enviado!['country']?.toString());
        return http.Response(
          jsonEncode({
            'access_token': 'tok',
            'token_type': 'bearer',
            'tienda': enviado!['nombre_tienda'],
            'tienda_id': 't1',
            'store_id': 't1',
            'role': 'owner',
            'employee_name': 'Dueño',
            'business_mode': enviado!['business_mode'],
            'language': 'es',
            'currency_code': country.currencyCode,
            'currency_symbol': country.currencySymbol,
            'country_phone_code': country.phoneCode,
            'timezone': country.timezone,
            'country': country.code,
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => RegisterBusinessDialog.show(context, api: api),
                child: const Text('Abrir registro'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir registro'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('PAÍS'), findsOneWidget);
    expect(find.text(r'Moneda automática: $ (Peso mexicano)'), findsOneWidget);
    expect(find.text('México · Tienda / Comida'), findsOneWidget);
    expect(find.text('Tienda'), findsOneWidget);
    expect(find.text('Comida'), findsOneWidget);

    await tester.ensureVisible(find.text('Guatemala'));
    await tester.pump();
    await tester.tap(find.text('Guatemala'));
    await tester.pump();
    expect(find.text('Moneda automática: Q (Quetzal)'), findsOneWidget);
    expect(find.text('Abarrotería'), findsOneWidget);
    expect(find.text('Comedor'), findsOneWidget);
    expect(find.text('Guatemala · Abarrotería / Comedor'), findsOneWidget);

    await tester.ensureVisible(find.text('Nicaragua'));
    await tester.pump();
    await tester.tap(find.text('Nicaragua'));
    await tester.pump();
    expect(find.text(r'Moneda automática: C$ (Córdoba)'), findsOneWidget);
    expect(find.text('Pulpería'), findsOneWidget);
    expect(find.text('Nicaragua · Pulpería / Comedor'), findsOneWidget);

    final campos = find.byType(TextFormField);
    expect(campos, findsNWidgets(4));
    await tester.enterText(campos.at(0), 'Pulpería Azul');
    await tester.enterText(campos.at(1), 'dueno');
    await tester.enterText(campos.at(2), 'secret1');
    await tester.enterText(campos.at(3), 'secret1');
    await tester.ensureVisible(find.text('Crear negocio y entrar'));
    await tester.pump();
    await tester.tap(find.text('Crear negocio y entrar'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['country'], 'NI');
    expect(enviado!['business_mode'], 'retail');
    expect(enviado!.containsKey('currency_code'), isFalse);
    expect(enviado!.containsKey('currency_symbol'), isFalse);
    expect(find.byType(RegisterBusinessDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ajustes: país actualiza moneda y guarda solo country', (
    tester,
  ) async {
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 't1',
    );
    addTearDown(ApiConfig.clearSession);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      if (request.method == 'PATCH' &&
          request.url.path.endsWith('/stores/settings')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        final country = CountryConfig.byCode(enviado!['country']?.toString());
        return http.Response(
          jsonEncode({
            'id': 't1',
            'nombre': 'Mi Tienda',
            'business_mode': 'retail',
            'language': enviado!['language'] ?? 'es',
            'country': country.code,
            'currency_code': country.currencyCode,
            'currency_symbol': country.currencySymbol,
            'country_phone_code': country.phoneCode,
            'timezone': country.timezone,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => IdiomaRegionDialog.show(context, api: api),
                child: const Text('Abrir ajustes'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir ajustes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('PAÍS'), findsOneWidget);
    expect(find.text(r'Moneda automática: $ (Peso mexicano)'), findsOneWidget);
    expect(
      find.text('Zona horaria: America/Mexico_City · Lada +52'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.textContaining('Costa Rica'));
    await tester.pump();
    await tester.tap(find.textContaining('Costa Rica'));
    await tester.pump();
    expect(
      find.text('Moneda automática: ₡ (Colón costarricense)'),
      findsOneWidget,
    );
    expect(find.text('Costa Rica · Pulpería / Soda'), findsOneWidget);
    expect(
      find.text('Zona horaria: America/Costa_Rica · Lada +506'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Guardar'));
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, {'language': 'es', 'country': 'CR'});
    expect(AppSettings.country, 'CR');
    expect(AppSettings.currencyCode, 'CRC');
    expect(AppSettings.currencySymbol, '₡');
    expect(AppSettings.timezone, 'America/Costa_Rica');
    expect(find.byType(IdiomaRegionDialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
