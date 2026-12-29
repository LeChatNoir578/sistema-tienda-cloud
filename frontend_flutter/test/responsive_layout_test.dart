import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/login_screen.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/services/productos_cache.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/responsive_layout.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    ProductosCache.limpiarMemoria();
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Tienda Responsive',
      role: 'owner',
      businessMode: 'retail',
      storeId: 'store-responsive',
    );
    addTearDown(ApiConfig.clearSession);
  });

  test('Breakpoints ligeros separan móvil, tablet y laptop', () {
    expect(Responsive.esMovil(390), isTrue);
    expect(Responsive.esMovil(599), isTrue);
    expect(Responsive.esMovil(600), isFalse);
    expect(Responsive.esTablet(600), isTrue);
    expect(Responsive.esTablet(900), isTrue);
    expect(Responsive.esTablet(1024), isTrue);
    expect(Responsive.esDesktop(1025), isTrue);
    expect(Responsive.usaRail(900), isFalse);
    expect(Responsive.usaRail(901), isTrue);
    expect(Responsive.columnasCatalogo(800), 3);
    expect(Responsive.columnasCatalogo(1200), 4);
    expect(Responsive.anchoFormulario(390), 470);
    expect(Responsive.anchoFormulario(800), 900);
    expect(Responsive.anchoFormulario(1440), 900);
  });

  testWidgets(
    'ResponsiveCenter no envuelve nada en móvil y limita a 900 en tablet',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ResponsiveCenter(child: Text('Contenido'))),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(ResponsiveCenter),
          matching: find.byType(ConstrainedBox),
        ),
        findsNothing,
      );

      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pump();

      final constrained = tester.widget<ConstrainedBox>(
        find.descendant(
          of: find.byType(ResponsiveCenter),
          matching: find.byType(ConstrainedBox),
        ),
      );
      expect(constrained.constraints.maxWidth, 900);
      expect(
        find.descendant(
          of: find.byType(ResponsiveCenter),
          matching: find.byType(Center),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('ResponsiveRailScaffold aparece sólo por encima de 900 px', (
    tester,
  ) async {
    var seleccionado = -1;
    Widget construir() => MaterialApp(
      home: Scaffold(
        body: ResponsiveRailScaffold(
          destinations: const [
            NavigationRailDestination(
              icon: Icon(Icons.point_of_sale_outlined),
              label: Text('Ventas'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.shopping_cart_outlined),
              label: Text('Cuenta'),
            ),
          ],
          onDestinationSelected: (i) => seleccionado = i,
          child: const Center(child: Text('Pantalla')),
        ),
      ),
    );

    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(construir());
    expect(find.byType(NavigationRail), findsNothing);

    tester.view.physicalSize = const Size(1200, 900);
    await tester.pump();
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.tap(find.byIcon(Icons.shopping_cart_outlined));
    expect(seleccionado, 1);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('Login limita el ancho del formulario a 900 px en laptop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: LoginScreen()),
    );
    expect(tester.takeException(), isNull);
    final forms = find.byType(Form);
    expect(forms, findsOneWidget);
    final constrained = tester.widget<ConstrainedBox>(
      find.ancestor(of: forms, matching: find.byType(ConstrainedBox)).first,
    );
    expect(constrained.constraints.maxWidth, 900);
  });

  ApiService apiConProductos() {
    final producto = {
      'id': 'p1',
      'nombre': 'Refresco Lunar',
      'barcode': '7501055300011',
      'cantidad': 9,
      'precio_venta': 18.5,
      'categoria': 'Bebidas',
    };
    return ApiService(
      client: MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path.endsWith('/productos')) {
          return http.Response(
            jsonEncode([producto]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      }),
    );
  }

  Future<void> pumpDashboard(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: DashboardScreen(api: apiConProductos()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
  }

  testWidgets('POS móvil (<600) conserva la columna única y sin rail', (
    tester,
  ) async {
    await pumpDashboard(tester, const Size(390, 844));

    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(SingleChildScrollView), findsWidgets);
    expect(find.text('Cuenta de cobro'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    final grilla = tester.widget<GridView>(find.byType(GridView));
    expect(
      grilla.gridDelegate,
      isA<SliverGridDelegateWithMaxCrossAxisExtent>(),
    );
    expect(find.text('Refresco Lunar'), findsOneWidget);
  });

  testWidgets('POS tablet (600–1024) usa 2 columnas y grilla de 3 columnas', (
    tester,
  ) async {
    await pumpDashboard(tester, const Size(820, 1000));

    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
    final grilla = tester.widget<GridView>(find.byType(GridView));
    expect(
      grilla.gridDelegate,
      isA<SliverGridDelegateWithFixedCrossAxisCount>(),
    );
    expect(
      (grilla.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      3,
    );
    // Ticket fijo a la derecha con cobro siempre visible.
    expect(find.text('Cuenta de cobro'), findsOneWidget);
    expect(find.text('COBRAR'), findsWidgets);
    expect(find.text('Refresco Lunar'), findsOneWidget);
  });

  testWidgets(
    'POS laptop (>1024) añade NavigationRail y grilla de 4 columnas',
    (tester) async {
      await pumpDashboard(tester, const Size(1440, 900));

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(GridView), findsOneWidget);
      final grilla = tester.widget<GridView>(find.byType(GridView));
      expect(
        (grilla.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        4,
      );
      expect(find.text('Cuenta de cobro'), findsOneWidget);
      expect(find.text('COBRAR'), findsWidgets);
    },
  );
}
