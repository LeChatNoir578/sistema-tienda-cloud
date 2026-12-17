import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/login_screen.dart';
import 'package:sistema_tienda_cloud/dialogs/create_category_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/search_add_panel.dart';
import 'package:sistema_tienda_cloud/services/category_service.dart';
import 'package:sistema_tienda_cloud/models/cuenta.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/utils/categorias.dart';
import 'package:sistema_tienda_cloud/widgets/category_dropdown.dart';
import 'package:sistema_tienda_cloud/widgets/scan_button.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: GlassThemeScope(theme: ScreenTheme.dashboardFallback, child: child),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets(
    'Mobile dashboard scrolls to search + scan without overflow errors',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pump(tester, const DashboardScreen());
      await tester.pump(const Duration(seconds: 1));

      // No hay render overflow ni layout exceptions (unbounded height, etc.).
      expect(tester.takeException(), isNull);

      // En móvil el body es un scroll unificado.
      expect(find.byType(SingleChildScrollView), findsWidgets);

      // Buscar + Escanear existen y se pueden alcanzar haciendo scroll.
      final searchField = find.byType(TextFormField).first;
      expect(searchField, findsOneWidget);
      expect(find.byType(ScanButton), findsOneWidget);

      // Scroll unificado: bajar y subir sin excepciones ni recortes.
      final scrollable = find.byType(Scrollable).first;
      await tester.drag(scrollable, const Offset(0, -500));
      await tester.pump();
      await tester.drag(scrollable, const Offset(0, -500));
      await tester.pump();
      await tester.drag(scrollable, const Offset(0, 400));
      await tester.pump();

      expect(tester.takeException(), isNull);

      // Scroll de vuelta para verificar que se puede subir y bajar.
      await tester.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -400),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CategoryDropdown opens and lists official categories + pendientes',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var selected = '__todas__';
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => Padding(
            padding: const EdgeInsets.all(16),
            child: CategoryDropdown(
              value: selected,
              options: [
                const CategoryOption(
                  value: '__todas__',
                  label: 'Todas las categorías',
                ),
                CategoryOption(
                  value: '__pendientes__',
                  label: 'Pendientes de precio',
                  badge: true,
                ),
                for (final c in kCategoriasTienda)
                  CategoryOption(value: c, label: c),
              ],
              onChanged: (v) => setState(() => selected = v),
            ),
          ),
        ),
      );

      expect(find.text('Todas las categorías'), findsOneWidget);
      await tester.tap(find.text('Todas las categorías'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Icono v/^: keyboard_arrow_down presente.
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsWidgets);

      expect(find.text('Pendientes de precio'), findsOneWidget);
      expect(find.text('Chicles en general'), findsOneWidget);

      // El menú es perezoso: se baja hasta cada categoría para verificarla.
      final menu = find.byType(ListView).last;
      for (final nombre in [
        'Pastillas',
        'Focos',
        'Bimbo',
        'Sabritas',
        'Sabritas Leo',
        'Barcel',
        'Galletas Gamesa',
        'Tortillas en general',
        'Coca-Cola',
        'Pepsi',
        'General / Otros',
      ]) {
        await tester.dragUntilVisible(
          find.text(nombre),
          menu,
          const Offset(0, -120),
        );
        expect(find.text(nombre), findsOneWidget);
      }

      await tester.tap(find.text('General / Otros').last);
      await tester.pump();
      expect(selected, 'General / Otros');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Lunar Stillness palette constants', (tester) async {
    expect(AppTheme.velvetBlack, const Color(0xFF0D0E15));
    expect(AppTheme.velvetSurface, const Color(0xFF262C3E));
    expect(AppTheme.glassSurface, const Color(0xFF262C3E));
    expect(AppTheme.sand, const Color(0xFFD8BCA8));
    expect(AppTheme.sandLight, const Color(0xFFF2ECE4));
    expect(AppTheme.slateSecondary, const Color(0xFF404457));
    expect(AppTheme.silverMuted, const Color(0xFF92827F));
    expect(AppTheme.roseMuted, const Color(0xFFAE968D));
    expect(AppTheme.borderMuted, const Color(0xFF7D7477));
  });

  testWidgets('Moon icon replaces storefront in dashboard + login headers', (
    tester,
  ) async {
    await _pump(tester, const DashboardScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.nightlight_round), findsWidgets);
    expect(find.byIcon(Icons.storefront_rounded), findsNothing);
  });

  testWidgets('Moon icon replaces Flutter/storefront logo in login header', (
    tester,
  ) async {
    await _pump(tester, const LoginScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.nightlight_round), findsWidgets);
    expect(find.byIcon(Icons.storefront_rounded), findsNothing);
  });

  testWidgets('SearchAddPanel adds searched product to the shared cart', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/productos')) {
        return http.Response(
          jsonEncode([
            {
              'id': '64b00000000000000000001',
              'nombre': 'Refresco Lunar',
              'codigo_barras': '7501055300011',
              'cantidad': 9,
              'precio_venta': 18.5,
              'categoria': 'Coca-Cola',
              'especificaciones': '600 ml',
              'needs_completion': false,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    final api = ApiService(client: client);
    final cuenta = Cuenta();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: Scaffold(
            body: SingleChildScrollView(
              child: SearchAddPanel(
                api: api,
                cuenta: cuenta,
                onCuentaCambiada: () {},
              ),
            ),
          ),
        ),
      ),
    );
    // Pumps acotados: el indicador de carga anima indefinidamente y
    // `pumpAndSettle` nunca terminaría.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Refresco Lunar'), findsOneWidget);
    expect(find.text('Coca-Cola'), findsOneWidget);
    expect(find.text('Stock 9'), findsOneWidget);

    await tester.tap(find.text('+ Agregar al carrito'));
    await tester.pump();

    expect(cuenta.renglones, 1);
    expect(cuenta.unidades, 1);
    expect(cuenta.total, 18.5);
    expect(cuenta.entryMethod, 'search');
  });

  testWidgets('MethodSelector toggles between search and scanner', (
    tester,
  ) async {
    var selected = 'scanner';
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) => MethodSelector(
          selected: selected,
          onChanged: (v) => setState(() => selected = v),
        ),
      ),
    );
    expect(selected, 'scanner');
    await tester.tap(find.text('Buscar y agregar'));
    await tester.pump();
    expect(selected, 'search');
    await tester.tap(find.text('Escanear código'));
    await tester.pump();
    expect(selected, 'scanner');
  });

  testWidgets(
    'CategoryDropdown offers + Crear nueva categoría and selects it',
    (tester) async {
      var selected = kCategoriasTienda.first;
      await _pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => Padding(
            padding: const EdgeInsets.all(16),
            child: CategoryDropdown(
              value: selected,
              onCreate: () async => 'Lácteos',
              options: [
                for (final c in kCategoriasTienda)
                  CategoryOption(value: c, label: c),
              ],
              onChanged: (v) => setState(() => selected = v),
            ),
          ),
        ),
      );

      await tester.tap(find.text(kCategoriasTienda.first));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.dragUntilVisible(
        find.text('+ Crear nueva categoría'),
        find.byType(ListView).last,
        const Offset(0, -120),
      );
      expect(find.text('+ Crear nueva categoría'), findsOneWidget);
      await tester.tap(find.text('+ Crear nueva categoría'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(selected, 'Lácteos');
    },
  );

  testWidgets('CreateCategoryDialog persists name in the category cache', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    final client = MockClient((request) async {
      if (request.url.path.endsWith('/categories') &&
          request.method == 'POST') {
        return http.Response(
          jsonEncode({'id': 'cat-1', 'nombre': 'Papelería'}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    String? creada;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    creada = await CreateCategoryDialog.show(context, api: api);
                  },
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextFormField), 'Papelería');
    await tester.tap(find.text('Guardar categoría'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(creada, 'Papelería');
    expect(CategoryService.instance.categorias.value, contains('Papelería'));
  });
}
