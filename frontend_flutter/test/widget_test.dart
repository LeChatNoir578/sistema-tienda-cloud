import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/main.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/login_screen.dart';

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

  testWidgets('La app muestra la pantalla de login', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const TiendaApp());
    await tester.pump();

    expect(find.text('Sistema Tienda'), findsOneWidget);
    expect(find.text('Entrar al panel'), findsOneWidget);
    expect(find.text('Crear perfil de negocio'), findsOneWidget);
    expect(find.text('Usuario'), findsOneWidget);
    expect(find.text('Contraseña'), findsOneWidget);

    // Login limpio: sin textos técnicos ni configuración de servidor.
    expect(find.text('Configurar servidor'), findsNothing);
    expect(find.textContaining('Sesión protegida'), findsNothing);
    expect(find.textContaining('onrender.com'), findsNothing);
    expect(find.textContaining('Sistema de Tienda Cloud'), findsNothing);
    expect(find.byIcon(Icons.nightlight_round), findsOneWidget);
  });

  testWidgets('La app reanuda la sesión guardada sin pedir credenciales', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await ApiConfig.saveSession(token: 'token-guardado', tienda: 'Mi Tienda');
    await tester.pumpWidget(const TiendaApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(DashboardScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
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
