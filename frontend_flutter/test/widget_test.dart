import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/main.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/login_screen.dart';
import 'package:sistema_tienda_cloud/screens/wake_up_screen.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() async {
    // Estado limpio entre pruebas (valores estáticos de ApiConfig).
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.clearSession();
  });

  test('ScreenTheme.parsea la calibración del login', () {
    const fallback = ScreenTheme.loginFallback;
    final theme = ScreenTheme.fromJson({
      'id': 'bg_arco_mediterraneo',
      'asset_path': 'assets/images/fondo_login.jpg',
      'color_palette': {'primary_blue': '#195396', 'sky_light_blue': '#85C7EB'},
      'glassmorphism_calibration': {
        'background_scrim_overlay': 'rgba(12, 24, 38, 0.36)',
        'glass_tint_color': '#0F233A',
        'glass_opacity_start': 0.24,
        'glass_opacity_end': 0.10,
        'blur_sigma_x': 18.0,
        'blur_sigma_y': 18.0,
        'border_color': 'rgba(255, 255, 255, 0.35)',
        'border_width': 1.2,
        'text_primary': '#FFFFFF',
        'text_secondary': '#E2EEF8',
        'accent_button': '#1E6BB8',
        'accent_highlight': '#E36B88',
      },
    }, fallback: fallback);

    expect(theme.id, 'bg_arco_mediterraneo');
    expect(theme.assetPath, 'assets/images/fondo_login.jpg');
    expect(theme.glassTintColor, const Color(0xFF0F233A));
    expect(theme.scrimOverlay.a, closeTo(0.36, 0.01));
    expect(theme.scrimOverlay.r, closeTo(12 / 255, 0.01));
    expect(theme.scrimOverlay.g, closeTo(24 / 255, 0.01));
    expect(theme.scrimOverlay.b, closeTo(38 / 255, 0.01));
    expect(theme.glassOpacityStart, 0.24);
    expect(theme.glassOpacityEnd, 0.10);
    expect(theme.blurSigmaX, 18.0);
    expect(theme.blurSigmaY, 18.0);
    expect(theme.borderWidth, 1.2);
    expect(theme.borderColor.a, closeTo(0.35, 0.01));
    expect(theme.accentHighlight, const Color(0xFFE36B88));
    expect(theme.fallbackColors.length, greaterThanOrEqualTo(2));
  });

  test('ScreenTheme usa el fallback con JSON inválido', () {
    final theme = ScreenTheme.fromJson(
      const {},
      fallback: ScreenTheme.dashboardFallback,
    );
    expect(theme.assetPath, 'assets/images/fondo_paisaje.jpg');
    expect(theme.blurSigmaX, 0.0); // sin BackdropFilter (rendimiento móvil)
    expect(theme.glassTintColor, const Color(0xFF1C3D42)); // Pallasite
  });

  testWidgets('La app abre en la pantalla de carga', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const TiendaApp());
    await tester.pump();

    expect(find.byType(WakeUpScreen), findsOneWidget);
    expect(find.text('Sistema Tienda'), findsOneWidget);
    expect(find.text('Iniciando sistema...'), findsOneWidget);
    expect(find.text('Entrar al panel'), findsNothing);
  });

  ApiService apiSalud({bool responde = true}) {
    return ApiService(
      client: MockClient((request) async {
        if (request.url.path.endsWith('/health')) {
          return responde
              ? http.Response(
                  '{"status":"ok"}',
                  200,
                  headers: {'content-type': 'application/json'},
                )
              : http.Response('{}', 503);
        }
        return http.Response('{}', 404);
      }),
    );
  }

  testWidgets('La pantalla de carga entra al panel con sesión guardada', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await ApiConfig.saveSession(
      token: 'token-guardado',
      tienda: 'Mi Tienda',
      role: 'owner',
      employeeName: 'Dueño',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: WakeUpScreen(
          api: apiSalud(),
          intervaloReintento: const Duration(milliseconds: 100),
          transicion: const Duration(milliseconds: 10),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
  });

  testWidgets('Sin servidor muestra "Sin conexión" con Reintentar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await ApiConfig.saveSession(
      token: 'token-guardado',
      tienda: 'Mi Tienda',
      role: 'owner',
      employeeName: 'Dueño',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: WakeUpScreen(
          api: apiSalud(responde: false),
          totalEspera: const Duration(seconds: 2),
          intervaloReintento: const Duration(milliseconds: 100),
          mostrarOfflineDesde: const Duration(seconds: 1),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Sin conexión al servidor'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
    expect(find.text('Entrar sin conexión'), findsOneWidget);
  });

  testWidgets('El login recuerda el último usuario (nunca la contraseña)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await ApiConfig.recordarUsuario('maria');
    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
    await tester.pump();

    expect(find.text('maria'), findsOneWidget);
    // El campo de contraseña queda vacío.
    final inputs = tester.widgetList<EditableText>(find.byType(EditableText));
    expect(inputs.any((i) => i.controller.text.isEmpty), isTrue);
  });
}
