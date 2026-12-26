import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/dialogs/subscription_modal.dart';
import 'package:sistema_tienda_cloud/models/admin.dart';
import 'package:sistema_tienda_cloud/screens/admin_screen.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/wake_up_screen.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/mode_banners.dart';
import 'package:sistema_tienda_cloud/widgets/subscription_banner.dart';

http.Response _jsonOk(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, Object> _settingsPagado() => <String, Object>{
  'business_mode': 'retail',
  'subscription_status': 'active',
  'subscription_expires_at': DateTime.now()
      .add(const Duration(days: 30))
      .toUtc()
      .toIso8601String(),
  'free_item_limit': 10,
  'subscription_record_count': 1,
};

void main() {
  test('Lifetime ignora vencimientos y nunca alerta ni bloquea', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);
    final ayer = DateTime.now().subtract(const Duration(days: 30));

    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
      subscriptionExpiresAt: ayer,
    );
    expect(ApiConfig.subscriptionStatus, 'lifetime');
    expect(ApiConfig.esVitalicio, isTrue);
    expect(ApiConfig.esSoloLectura, isFalse);
    expect(ApiConfig.subscriptionExpiresAt, isNull);
    expect(ApiConfig.diasParaVencer, isNull);
    expect(ApiConfig.porVencer, isFalse);

    await ApiConfig.actualizarSuscripcion({
      'subscription_status': 'lifetime',
      'subscription_expires_at': ayer.toUtc().toIso8601String(),
      'subscription_record_count': 999,
    });
    expect(ApiConfig.subscriptionStatus, 'lifetime');
    expect(ApiConfig.subscriptionExpiresAt, isNull);
    expect(ApiConfig.diasParaVencer, isNull);
    expect(ApiConfig.porVencer, isFalse);
    expect(ApiConfig.esSoloLectura, isFalse);

    // Aunque otra respuesta mande sólo una fecha vencida, sigue vitalicio.
    await ApiConfig.actualizarSuscripcion({
      'subscription_expires_at': ayer.toUtc().toIso8601String(),
    });
    expect(ApiConfig.subscriptionStatus, 'lifetime');
    expect(ApiConfig.subscriptionExpiresAt, isNull);

    // Ni un evento de vencimiento degrada una sesión vitalicia.
    ApiConfig.marcarSuscripcionVencida();
    expect(ApiConfig.subscriptionStatus, 'lifetime');
    expect(ApiConfig.esSoloLectura, isFalse);
    expect(ApiConfig.porVencer, isFalse);
  });

  testWidgets('Lifetime: sin alertas de cobro en banners', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);
    await ApiConfig.actualizarSuscripcion({
      'subscription_status': 'lifetime',
      'subscription_expires_at': DateTime.now()
          .subtract(const Duration(days: 1))
          .toUtc()
          .toIso8601String(),
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Column(
            children: [
              const SubscriptionBanner(),
              ModeBanners(onVolver: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Tu plan vence'), findsNothing);
    expect(find.textContaining('Plan vencido'), findsNothing);
    expect(find.textContaining('Modo exploración'), findsNothing);
    expect(find.text('Renovar'), findsNothing);
    expect(find.text('Ver planes'), findsNothing);
  });

  test('Modelo admin: lifetime con fecha vieja no vence ni alerta', () {
    final s = AdminSuscripcion.fromJson({
      'id': 's1',
      'name': 'Mi Tienda',
      'subscription_status': 'lifetime',
      'subscription_expires_at': DateTime.now()
          .subtract(const Duration(days: 2))
          .toUtc()
          .toIso8601String(),
      'days_remaining': -2,
    });
    expect(s.esVitalicio, isTrue);
    expect(s.soloLectura, isFalse);
    expect(s.porVencer, isFalse);
  });

  testWidgets('Panel admin: lifetime no muestra suspender ni vencimiento', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      employeeName: 'Soporte',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/admin/stores')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          path.endsWith('/admin/stores/subscriptions')) {
        return http.Response(
          jsonEncode([
            {
              'id': 's1',
              'store_id': 's1',
              'name': 'Mi Tienda',
              'business_mode': 'retail',
              'subscription_status': 'lifetime',
              'subscription_expires_at': DateTime.now()
                  .subtract(const Duration(days: 2))
                  .toUtc()
                  .toIso8601String(),
              'days_remaining': -2,
              'free_item_limit': 10,
              'record_count': 3,
              'last_payment_at': null,
              'last_payment_notes': null,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: AdminScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('Suscripciones'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Vitalicio'), findsWidgets);
    expect(find.text('Suspender'), findsNothing);
    expect(find.textContaining('Por vencer'), findsNothing);
    expect(find.textContaining('vence'), findsNothing);
    expect(find.text('Vencido'), findsNothing);
    expect(find.textContaining('registros'), findsOneWidget);
  });

  testWidgets('Al abrir Plan y Suscripción refresca el plan pagado y quita '
      'el modo exploración', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
    );
    addTearDown(ApiConfig.clearSession);

    final client = MockClient((request) async {
      if (request.method == 'GET' &&
          request.url.path.endsWith('/stores/settings')) {
        return _jsonOk(_settingsPagado());
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: SubscriptionBanner(api: api)),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Modo exploración'), findsOneWidget);

    await tester.tap(find.text('Ver planes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(ApiConfig.subscriptionStatus, 'active');
    expect(ApiConfig.esSoloLectura, isFalse);
    expect(find.textContaining('Modo exploración'), findsNothing);
    expect(find.byType(SubscriptionModal), findsOneWidget);
    expect(find.text('Tu plan Pro está activo.'), findsOneWidget);
  });

  testWidgets('Al abrir el panel de la tienda refresca la suscripción desde '
      'el backend', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/stores/settings')) {
        return _jsonOk(_settingsPagado());
      }
      if (request.method == 'GET' &&
          (path.endsWith('/productos') || path.endsWith('/categories'))) {
        return _jsonOk(const <Object>[]);
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: DashboardScreen(api: ApiService(client: client)),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(ApiConfig.subscriptionStatus, 'active');
    expect(find.textContaining('Modo exploración'), findsNothing);
  });

  testWidgets('Al recargar la app refresca el estado de la suscripción', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/health')) {
        return _jsonOk(const {'status': 'ok'});
      }
      if (request.method == 'GET' && path.endsWith('/stores/settings')) {
        return _jsonOk(_settingsPagado());
      }
      if (request.method == 'GET' &&
          (path.endsWith('/productos') || path.endsWith('/categories'))) {
        return _jsonOk(const <Object>[]);
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: WakeUpScreen(
          api: ApiService(client: client),
          transicion: const Duration(milliseconds: 10),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(ApiConfig.subscriptionStatus, 'active');
    expect(ApiConfig.esSoloLectura, isFalse);
    expect(find.byType(DashboardScreen), findsOneWidget);
  });
}
