import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/models/deudor.dart';
import 'package:sistema_tienda_cloud/screens/admin_screen.dart';
import 'package:sistema_tienda_cloud/screens/corte_meseros_screen.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/deudores_screen.dart';
import 'package:sistema_tienda_cloud/screens/empleados_screen.dart';
import 'package:sistema_tienda_cloud/screens/food_screen.dart';
import 'package:sistema_tienda_cloud/screens/hardware_screen.dart';
import 'package:sistema_tienda_cloud/dialogs/register_business_dialog.dart';
import 'package:sistema_tienda_cloud/screens/invoice_scanner_screen.dart';
import 'package:sistema_tienda_cloud/screens/login_screen.dart';
import 'package:sistema_tienda_cloud/screens/proveedores_screen.dart';
import 'package:sistema_tienda_cloud/dialogs/add_product_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/backup_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/cantidad_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/manual_amount_pad.dart';
import 'package:sistema_tienda_cloud/dialogs/pricing_settings_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/create_category_dialog.dart';
import 'package:sistema_tienda_cloud/dialogs/search_add_panel.dart';
import 'package:sistema_tienda_cloud/dialogs/subscription_modal.dart';
import 'package:sistema_tienda_cloud/utils/whatsapp.dart';
import 'package:sistema_tienda_cloud/services/anaqueles_cache.dart';
import 'package:sistema_tienda_cloud/services/category_service.dart';
import 'package:sistema_tienda_cloud/services/empleados_cache.dart';
import 'package:sistema_tienda_cloud/models/anaquel.dart';
import 'package:sistema_tienda_cloud/models/cuenta.dart';
import 'package:sistema_tienda_cloud/models/empleado.dart';
import 'package:sistema_tienda_cloud/models/producto.dart';
import 'package:sistema_tienda_cloud/models/asistente.dart';
import 'package:sistema_tienda_cloud/services/assistant_bridge.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/widgets/assistant_face.dart';
import 'package:sistema_tienda_cloud/widgets/assistant_floating_bubble.dart';
import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/app_settings.dart';
import 'package:sistema_tienda_cloud/l10n/app_strings.dart';
import 'package:sistema_tienda_cloud/utils/barcode.dart';
import 'package:sistema_tienda_cloud/utils/edad.dart';
import 'package:sistema_tienda_cloud/utils/formatters.dart';
import 'package:sistema_tienda_cloud/screens/rancho_screen.dart';
import 'package:sistema_tienda_cloud/utils/voice_order_parser.dart';
import 'package:sistema_tienda_cloud/widgets/hid_scanner_listener.dart';
import 'package:sistema_tienda_cloud/widgets/marca_icono.dart';
import 'package:sistema_tienda_cloud/widgets/subscription_banner.dart';
import 'package:sistema_tienda_cloud/widgets/subscription_gate.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/action_preview_card.dart';
import 'package:sistema_tienda_cloud/utils/categorias.dart';
import 'package:sistema_tienda_cloud/widgets/category_dropdown.dart';
import 'package:sistema_tienda_cloud/widgets/curved_lines_loader.dart';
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
  setUp(() {
    // Por defecto la guía ya se vio; su prueba la desactiva explícitamente.
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
  });

  testWidgets(
    'Mobile dashboard scrolls to search + scan without overflow errors',
    (tester) async {
      await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
      addTearDown(ApiConfig.clearSession);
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

  testWidgets('Black Chasm & Cautious Blue palette constants', (tester) async {
    expect(AppTheme.velvetBlack, const Color(0xFF132E32));
    expect(AppTheme.velvetSurface, const Color(0xFF1C3D42));
    expect(AppTheme.glassSurface, const Color(0xFF1C3D42));
    expect(AppTheme.sand, const Color(0xFFD6DEE5));
    expect(AppTheme.sandLight, const Color(0xFFD6DEE5));
    expect(AppTheme.mint, const Color(0xFFA8B7BF));
    expect(AppTheme.debtorSurface, const Color(0xFF334B51));
    expect(AppTheme.debtorText, const Color(0xFFD6DEE5));
    expect(AppTheme.glassBorder, const Color(0xFF526A6F));
  });

  testWidgets('CurvedLinesLoader se anima sin excepciones', (tester) async {
    await _pump(tester, const CurvedLinesLoader());
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CurvedLinesLoader), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('El ícono de marca MaLife aparece en dashboard y login', (
    tester,
  ) async {
    await _pump(tester, const DashboardScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MarcaIcono), findsWidgets);
    expect(find.byIcon(Icons.nightlight_round), findsNothing);
    expect(find.byIcon(Icons.storefront_rounded), findsNothing);
  });

  testWidgets('El ícono de marca MaLife aparece en el login', (tester) async {
    await _pump(tester, const LoginScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MarcaIcono), findsWidgets);
    expect(find.byIcon(Icons.nightlight_round), findsNothing);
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
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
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
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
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

  testWidgets('AddProductDialog sends the selected dynamic category', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    final previas = CategoryService.instance.categorias.value;
    CategoryService.instance.categorias.value = const [
      'Dulces',
      'Medicina',
      'General / Otros',
    ];
    addTearDown(() => CategoryService.instance.categorias.value = previas);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/productos') && request.method == 'POST') {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': '64b00000000000000000009',
            'nombre': enviado!['nombre'],
            'codigo_barras': null,
            'cantidad': enviado!['cantidad'],
            'precio_venta': enviado!['precio_venta'],
            'categoria': enviado!['categoria'],
            'especificaciones': null,
            'needs_completion': false,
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
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: AddProductDialog(api: api),
        ),
      ),
    );
    await tester.pump();

    final campos = find.byType(TextFormField);
    await tester.enterText(campos.at(0), 'Paleta de fresa');
    // Orden: nombre(0), código(1), cantidad(2), precio(3), specs(4).
    await tester.enterText(campos.at(3), '12.5');

    // Elegir "Dulces" en el selector dinámico.
    await tester.ensureVisible(find.text('General / Otros'));
    await tester.pump();
    await tester.tap(find.text('General / Otros'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Dulces').last);
    await tester.pump();

    await tester.ensureVisible(find.text('Guardar'));
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['categoria'], 'Dulces');
    expect(enviado!['nombre'], 'Paleta de fresa');
  });

  test('Producto.fromJson cae en General / Otros si falta la categoría', () {
    final producto = Producto.fromJson({'id': 'x', 'nombre': 'Y'});
    expect(producto.categoria, kCategoriaGeneral);
  });

  testWidgets('Inventory category badge moves a product with ONE request', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);
    CategoryService.instance.categorias.value = const [
      'Dulces',
      'General / Otros',
    ];

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? patchBody;
    var producto = {
      'id': '64b00000000000000000001',
      'nombre': 'Paleta',
      'codigo_barras': 'P-1',
      'cantidad': 5,
      'precio_venta': 10,
      'categoria': 'General / Otros',
      'especificaciones': null,
      'needs_completion': false,
      'actualizado_en': '2026-12-17T10:00:00Z',
    };
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        return http.Response(
          jsonEncode([producto]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/categories')) {
        return http.Response(
          jsonEncode([
            {'id': 'c1', 'nombre': 'Dulces'},
            {'id': 'c2', 'nombre': 'General / Otros'},
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if ((request.method == 'PATCH' || request.method == 'PUT') &&
          path.contains('/productos/')) {
        patchBody = jsonDecode(request.body) as Map<String, dynamic>;
        producto = {...producto, 'categoria': patchBody!['categoria']};
        return http.Response(
          jsonEncode(producto),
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
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: DashboardScreen(api: api),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Activa el filtro "General / Otros" para comprobar que el producto
    // sale de la vista filtrada al moverlo.
    await tester.ensureVisible(find.text('Todas las categorías').first);
    await tester.pump();
    await tester.tap(find.text('Todas las categorías').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(
      find.descendant(
        of: find.byType(CategoryDropdown),
        matching: find.text('General / Otros'),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final badge = find.descendant(
      of: find.byType(PopupMenuButton<String>),
      matching: find.text('General / Otros'),
    );
    await tester.ensureVisible(badge);
    await tester.pump();
    await tester.tap(badge);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // El menú muestra las categorías en memoria.
    expect(
      find.text('+ Crear nueva categoría'),
      findsOneWidget,
      reason: 'el menú del badge debe estar abierto',
    );
    expect(find.text('Dulces'), findsWidgets);
    await tester.tap(find.text('Dulces').last);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(patchBody, isNotNull);
    expect(patchBody!['categoria'], 'Dulces');
    expect(find.text('Movido a Dulces'), findsOneWidget);
    // Ya no pertenece a la vista filtrada por General / Otros.
    expect(find.text('Paleta'), findsNothing);
  });

  testWidgets('CantidadDialog: atajos, subtotal en vivo y aplicar', (
    tester,
  ) async {
    int? aplicada;
    await _pump(
      tester,
      Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () async {
              aplicada = await CantidadDialog.show(
                context,
                nombre: 'Chicles',
                precio: 2,
                inicial: 1,
                max: 100,
              );
            },
            child: const Text('abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Valor inicial ya seleccionado y subtotal en vivo.
    expect(find.text('1'), findsWidgets);
    expect(find.text('= \$2.00'), findsOneWidget);

    await tester.tap(find.text('+24'));
    await tester.pump();
    expect(find.text('24'), findsWidgets);
    expect(find.text('= \$48.00'), findsOneWidget);
    expect(find.text('24 × \$2.00'), findsOneWidget);

    await tester.tap(find.text('Aplicar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(aplicada, 24);
  });

  testWidgets('SearchAddPanel: cantidad manual agrega varias unidades', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    final client = MockClient((request) async {
      if (request.url.path.endsWith('/productos')) {
        return http.Response(
          jsonEncode([
            {
              'id': '64b00000000000000000001',
              'nombre': 'Chicles',
              'codigo_barras': '7501000000001',
              'cantidad': 60,
              'precio_venta': 2,
              'categoria': 'Chicles en general',
              'especificaciones': 'Caja',
              'needs_completion': false,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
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
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Toca el número de cantidad (con ícono de lápiz) y fija 24.
    await tester.tap(find.byIcon(Icons.edit_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('+24'));
    await tester.pump();
    await tester.tap(find.text('Aplicar'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(cuenta.unidades, 24);
    expect(cuenta.total, 48);
    expect(find.textContaining('Se agregaron 24 × Chicles'), findsOneWidget);
  });

  test('Cuenta permite vender sin stock y fijar cualquier cantidad', () {
    final cuenta = Cuenta();
    final producto = Producto.fromJson({
      'id': 'p1',
      'nombre': 'Pastillas',
      'cantidad': 10,
      'precio_venta': 3,
    });
    // Validación de existencias desactivada: se puede agregar de más.
    expect(cuenta.agregar(producto, cantidad: 15), isTrue);
    final item = cuenta.items.first;
    expect(item.cantidad, 15);

    cuenta.fijarCantidad(item, 24);
    expect(item.cantidad, 24);
    cuenta.fijarCantidad(item, 4);
    expect(item.cantidad, 4);
    expect(cuenta.total, 12);
    cuenta.fijarCantidad(item, 0);
    expect(cuenta.vacia, isTrue);
  });

  test('Cuenta agrega productos con stock 0', () {
    final cuenta = Cuenta();
    final sinStock = Producto.fromJson({
      'id': 'p2',
      'nombre': 'Paleta',
      'cantidad': 0,
      'precio_venta': 2,
    });
    expect(cuenta.agregar(sinStock), isTrue);
    expect(cuenta.unidades, 1);
    expect(cuenta.total, 2);
  });

  testWidgets('Editing a product keeps the inventory scroll position', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var getProductos = 0;
    final productos = <Map<String, dynamic>>[
      for (var i = 0; i < 12; i++)
        {
          'id': '64b0000000000000000000${i.toString().padLeft(2, '0')}',
          'nombre': 'Producto $i',
          'codigo_barras': 'COD-$i',
          'cantidad': 8,
          'precio_venta': 10 + i,
          'categoria': 'General / Otros',
          'especificaciones': null,
          'needs_completion': false,
          'actualizado_en': '2026-12-17T10:00:00Z',
        },
    ];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        getProductos += 1;
        return http.Response(
          jsonEncode(productos),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/categories')) {
        return http.Response(
          jsonEncode([
            {'id': 'c1', 'nombre': 'General / Otros'},
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if ((request.method == 'PUT' || request.method == 'PATCH') &&
          path.contains('/productos/')) {
        final id = path.split('/').last;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final index = productos.indexWhere((p) => p['id'] == id);
        productos[index] = {...productos[index], ...body};
        return http.Response(
          jsonEncode(productos[index]),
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
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: DashboardScreen(api: api),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Desliza el inventario hacia abajo.
    final page = find.byType(SingleChildScrollView).first;
    await tester.drag(page, const Offset(0, -500));
    await tester.pump();

    final scrollable = find
        .descendant(of: page, matching: find.byType(Scrollable))
        .first;
    final offsetAntes = tester
        .state<ScrollableState>(scrollable)
        .position
        .pixels;
    expect(offsetAntes, greaterThan(0));

    // Abre Editar en una tarjeta visible.
    final editar = find.byIcon(Icons.edit_rounded).hitTestable().first;
    await tester.tap(editar);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final campos = find.byType(TextFormField);
    await tester.enterText(campos.at(2), '99');
    await tester.ensureVisible(find.text('Guardar cambios'));
    await tester.pump();
    await tester.tap(find.text('Guardar cambios'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final offsetDespues = tester
        .state<ScrollableState>(scrollable)
        .position
        .pixels;
    expect(offsetDespues, offsetAntes);

    // No se recargó la lista al guardar (una sola carga inicial).
    expect(getProductos, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deudores: resumen, abono parcial con saldo en vivo y recarga', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var mariaDebe = 50.0;
    Map<String, dynamic> deudor(
      String id,
      String nombre,
      double debe, {
      String? motivo,
      List<Map<String, dynamic>> items = const [],
    }) => {
      'id': id,
      'name': nombre,
      'reason': motivo,
      'items': items,
      'total_debt': debe,
      'payments': [],
      'created_by': 'Dueño',
      'created_at': '2026-12-18T10:00:00Z',
      'updated_at': '2026-12-18T10:00:00Z',
    };
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/debtors')) {
        final lista = [
          deudor(
            'd1',
            'Doña María',
            mariaDebe,
            motivo: 'Paga el sábado',
            items: [
              {'name': 'Coca-Cola', 'quantity': 2, 'price': 10.0},
            ],
          ),
          deudor('d2', 'Don Pedro', 100, motivo: 'Paga el viernes'),
        ];
        return http.Response(
          jsonEncode({'debtors': lista, 'grand_total': mariaDebe + 100}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/pay')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final monto = (body['amount'] as num).toDouble();
        mariaDebe -= monto;
        return http.Response(
          jsonEncode({
            'status': 'partial',
            'abonado': monto,
            'remaining': mariaDebe,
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
        home: DeudoresScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Fiado / Deudores'), findsOneWidget);
    expect(find.text('\$150.00'), findsOneWidget);
    expect(find.text('2 personas con cuenta pendiente'), findsOneWidget);
    expect(find.text('Doña María'), findsOneWidget);
    expect(find.text('Paga el sábado'), findsOneWidget);
    expect(find.textContaining('Anotó: Dueño'), findsWidgets);
    expect(find.text('2× Coca-Cola'), findsOneWidget);
    expect(find.text('\$50.00'), findsOneWidget);

    await tester.tap(find.text('Pagar / Abonar').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Liquidar todo (\$50.00)'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, '20');
    await tester.pump();
    expect(find.text('\$30.00'), findsOneWidget); // nuevo saldo en vivo

    await tester.tap(find.text('Abonar'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(
      find.textContaining('Abono registrado. Resta: \$30.00'),
      findsOneWidget,
    );
  });

  test('Deudor.fromJson mapea items, pagos y totales', () {
    final deudor = Deudor.fromJson({
      'id': 'x',
      'name': 'Ana',
      'reason': 'Nota',
      'items': [
        {'name': 'Pan', 'quantity': 3, 'price': 2.5},
      ],
      'total_debt': 7.5,
      'payments': [
        {'amount': 5, 'date': '2026-12-18T11:00:00Z'},
      ],
    });
    expect(deudor.nombre, 'Ana');
    expect(deudor.motivo, 'Nota');
    expect(deudor.items.single.subtotal, 7.5);
    expect(deudor.itemsTexto, '3× Pan');
    expect(deudor.pagos.single.monto, 5);
    expect(deudor.totalDeuda, 7.5);
  });

  testWidgets('Importes y Encargos: listas, alta y marcar entregado local', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var getDeposits = 0;
    var getOrders = 0;
    final deposits = <Map<String, dynamic>>[
      {
        'id': 'dep1',
        'name': 'Doña María',
        'bottles_count': 3,
        'is_borrowed': false,
        'refund_amount': 45.0,
        'created_at': '2026-12-18T10:00:00Z',
      },
      {
        'id': 'dep2',
        'name': 'Don Pedro',
        'bottles_count': 2,
        'is_borrowed': true,
        'refund_amount': 0.0,
        'created_at': '2026-12-18T09:00:00Z',
      },
    ];
    final orders = <Map<String, dynamic>>[
      {
        'id': 'ord1',
        'name': 'Ana',
        'description': '2 cajas de galletas Marías',
        'created_at': '2026-12-18T10:00:00Z',
      },
    ];

    final client = MockClient((request) async {
      final path = request.url.path;
      final method = request.method;
      if (method == 'GET' && path.endsWith('/debtors')) {
        return http.Response(
          jsonEncode({'debtors': [], 'grand_total': 0}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (method == 'GET' && path.endsWith('/deposits')) {
        getDeposits += 1;
        return http.Response(
          jsonEncode(deposits),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (method == 'GET' && path.endsWith('/orders')) {
        getOrders += 1;
        return http.Response(
          jsonEncode(orders),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (method == 'POST' && path.endsWith('/deposits')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final nuevo = {
          'id': 'dep3',
          'name': body['name'],
          'bottles_count': body['bottles_count'],
          'is_borrowed': body['is_borrowed'],
          'refund_amount': body['is_borrowed'] ? 0.0 : body['refund_amount'],
          'created_at': '2026-12-18T11:00:00Z',
        };
        deposits.insert(0, nuevo);
        return http.Response(
          jsonEncode(nuevo),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (method == 'DELETE' && path.contains('/deposits/')) {
        final id = path.split('/').last;
        deposits.removeWhere((d) => d['id'] == id);
        return http.Response(
          jsonEncode({'ok': true, 'mensaje': 'Envases entregados'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (method == 'DELETE' && path.contains('/orders/')) {
        final id = path.split('/').last;
        orders.removeWhere((o) => o['id'] == id);
        return http.Response(
          jsonEncode({'ok': true, 'mensaje': 'Encargo entregado'}),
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
        home: DeudoresScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // --- Importes ---
    await tester.tap(find.text('Importes'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull, reason: 'tras abrir Importes');
    expect(getDeposits, 1);
    expect(find.text('Doña María'), findsOneWidget);
    expect(find.text('3 envases'), findsOneWidget);
    // Aparece en el resumen (total por regresar) y en la tarjeta.
    expect(find.text('\$45.00'), findsNWidgets(2));
    expect(find.text('Envase prestado (sin devolución)'), findsOneWidget);

    // Entregar el primero: sale de la lista sin recargar.
    await tester.tap(find.text('Marcar como entregado / resuelto').first);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Doña María'), findsNothing);
    expect(getDeposits, 1);

    // Alta de un importe prestado.
    await tester.tap(find.text('+ Agregar Importe'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: 'tras abrir el modal');
    await tester.enterText(find.byType(TextFormField).first, 'Luis');
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'tras marcar prestado');
    await tester.ensureVisible(find.text('Guardar Importe'));
    await tester.pump();
    await tester.tap(find.text('Guardar Importe'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(tester.takeException(), isNull, reason: 'tras guardar importe');
    expect(find.text('Luis'), findsOneWidget);
    expect(find.text('Envase prestado (sin devolución)'), findsNWidgets(2));
    expect(getDeposits, 1); // actualización local, sin recargar

    // --- Encargos ---
    await tester.tap(find.text('Encargos'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(getOrders, 1);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('2 cajas de galletas Marías'), findsOneWidget);

    await tester.tap(find.text('Completado / Entregado'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Ana'), findsNothing);
    expect(getOrders, 1);
  });

  testWidgets('Monto manual: suma varios precios y agrega a la cuenta', (
    tester,
  ) async {
    double? monto;
    String? concepto;
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: ManualAmountPad(
            onAdd: (m, c) {
              monto = m;
              concepto = c;
            },
          ),
        ),
      ),
    );

    // 15 + 22 = 37
    for (final tecla in ['1', '5']) {
      await tester.tap(find.text(tecla).first);
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('manual-op-+')));
    await tester.pump();
    for (final tecla in ['2', '2']) {
      await tester.tap(find.text(tecla).first);
      await tester.pump();
    }
    expect(find.text('\$37.00'), findsOneWidget);

    // Se confirma el 22 acumulado antes de teclear el siguiente precio.
    await tester.tap(find.byKey(const ValueKey('manual-op-+')));
    await tester.pump();

    // Punto decimal y borrar: 8.5 -> 8. -> 8
    await tester.tap(find.text('8').first);
    await tester.pump();
    await tester.tap(find.text('.').first);
    await tester.pump();
    await tester.tap(find.text('5').first);
    await tester.pump();
    expect(find.text('\$45.50'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.backspace_outlined));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.backspace_outlined));
    await tester.pump();
    expect(find.text('\$45.00'), findsOneWidget);

    await tester.ensureVisible(find.text('Agregar a la cuenta'));
    await tester.tap(find.text('Agregar a la cuenta'));
    await tester.pump();

    expect(monto, 45.0);
    expect(concepto, 'Venta rápida');
    // Se reinicia el visor.
    expect(find.text('\$0.00'), findsOneWidget);
  });

  testWidgets('MethodSelector ofrece los 3 métodos de cobro', (tester) async {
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
    expect(find.text('Buscar y agregar'), findsOneWidget);
    expect(find.text('Escanear código'), findsOneWidget);
    expect(find.text('Monto manual'), findsOneWidget);

    await tester.tap(find.text('Monto manual'));
    await tester.pump();
    expect(selected, 'manual');
  });

  testWidgets('Respaldo: descarga JSON/CSV y guarda copia en la nube', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var snapshots = [
      {
        'id': 's1',
        'fecha': '2026-12-19T10:00:00-06:00',
        'exported_at': '2026-12-19T10:00:00-06:00',
        'resumen': {'products': 3},
      },
    ];
    final downloads = <(String, String, String)>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/backup/snapshots')) {
        return http.Response(
          jsonEncode(snapshots),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/backup/export-json')) {
        return http.Response(
          jsonEncode({
            'exported_at': '2026-12-19T10:00:00-06:00',
            'products': [
              {'id': 'p1', 'nombre': 'Refresco'},
            ],
            'debtors': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          path.endsWith('/backup/export-csv/products')) {
        return http.Response.bytes(
          utf8.encode(
            '\ufeffnombre,codigo,categoria,especificaciones,precio\r\n'
            'Refresco,R-1,Coca-Cola,600 ml,18.5\r\n',
          ),
          200,
          headers: {'content-type': 'text/csv; charset=utf-8'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/backup/snapshot')) {
        final meta = {
          'id': 's2',
          'fecha': '2026-12-19T12:30:00-06:00',
          'exported_at': '2026-12-19T12:30:00-06:00',
          'resumen': {'products': 3},
        };
        snapshots = [meta, ...snapshots];
        return http.Response(
          jsonEncode(meta),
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
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: Scaffold(
            body: BackupDialog(
              api: api,
              onDescargar: (nombre, contenido, mime) =>
                  downloads.add((nombre, contenido, mime)),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.textContaining('Último respaldo guardado'), findsOneWidget);

    await tester.ensureVisible(
      find.text('Descargar Respaldo Completo (.json)'),
    );
    await tester.tap(find.text('Descargar Respaldo Completo (.json)'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(downloads, hasLength(1));
    expect(downloads.first.$1, startsWith('respaldo_tienda_'));
    expect(downloads.first.$1, endsWith('.json'));
    expect(downloads.first.$2, contains('"exported_at"'));

    await tester.ensureVisible(find.text('Exportar Inventario (.csv)'));
    await tester.tap(find.text('Exportar Inventario (.csv)'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(downloads, hasLength(2));
    expect(downloads.last.$1, startsWith('inventario_'));
    expect(downloads.last.$2.startsWith('\ufeff'), isTrue);
    expect(downloads.last.$3, 'text/csv');

    await tester.ensureVisible(find.text('Guardar copia en la nube'));
    await tester.tap(find.text('Guardar copia en la nube'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('2026-12-19 12:30'), findsOneWidget);
  });

  testWidgets('Cajero: sin cortes, respaldo ni quitar; con cobrar y fiado', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Test',
      role: 'cashier',
      employeeName: 'Ana',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester, const DashboardScreen());
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Cajero: Ana'), findsOneWidget);
    // Oculto para el cajero.
    expect(find.text('Ver Ganancias / Cortes'), findsNothing);
    expect(find.text('Quitar producto'), findsNothing);
    expect(find.byIcon(Icons.backup_outlined), findsNothing);
    // El engrane existe para todos, pero el menú no ofrece acciones de dueño.
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    // Disponible para el cajero.
    expect(find.text('COBRAR'), findsOneWidget);
    expect(find.text('FIADO / LIBRETA'), findsOneWidget);
    expect(find.text('PRODUCTOS'), findsOneWidget);
  });

  test('Contraseña de empleado exige mínimo 8 caracteres', () {
    expect(validarPasswordEmpleado('1234'), isNotNull);
    expect(validarPasswordEmpleado('1234567'), isNotNull);
    expect(validarPasswordEmpleado('        '), isNotNull);
    expect(validarPasswordEmpleado(''), isNotNull);
    expect(validarPasswordEmpleado('12345678'), isNull);
    expect(validarPasswordEmpleado('ClaveSegura1'), isNull);
  });

  testWidgets('Empleados: lista, activa/desactiva y elimina', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Test',
      role: 'owner',
      employeeName: 'Dueño',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var empleados = <Map<String, dynamic>>[
      {
        'id': 'e1',
        'name': 'Dueño',
        'username': 'admin',
        'role': 'owner',
        'active': true,
        'created_at': '2026-12-19T10:00:00Z',
      },
      {
        'id': 'e2',
        'name': 'Ana',
        'username': 'ana_caja',
        'role': 'cashier',
        'active': true,
        'created_at': '2026-12-19T11:00:00Z',
      },
    ];
    final parches = <Map<String, dynamic>>[];
    final eliminados = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/employees')) {
        return http.Response(
          jsonEncode(empleados),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.contains('/employees/')) {
        final cuerpo = jsonDecode(request.body) as Map<String, dynamic>;
        parches.add(cuerpo);
        final id = path.split('/').last;
        final index = empleados.indexWhere((e) => e['id'] == id);
        empleados[index] = {
          ...empleados[index],
          if (cuerpo['active'] != null) 'active': cuerpo['active'],
        };
        return http.Response(
          jsonEncode(empleados[index]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'DELETE' && path.contains('/employees/')) {
        final id = path.split('/').last;
        eliminados.add(id);
        empleados.removeWhere((e) => e['id'] == id);
        return http.Response(
          jsonEncode({'ok': true, 'mensaje': 'Empleado eliminado'}),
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
        home: EmpleadosScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('Dueño'), findsWidgets);
    expect(find.text('@ana_caja'), findsOneWidget);

    // Switch de Ana -> PATCH active:false.
    await tester.tap(find.byType(Switch).first);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(parches.single['active'], isFalse);

    // Eliminar a Ana (con confirmación).
    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Sí, borrar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(eliminados, ['e2']);
    expect(find.text('Ana'), findsNothing);
  });

  test(
    'EmpleadosCache: clave por tienda y giro, sin claves genéricas',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      addTearDown(ApiConfig.clearSession);
      await ApiConfig.saveSession(
        token: 't',
        tienda: 'Comida A',
        role: 'owner',
        businessMode: 'food',
        storeId: 'store-A',
      );

      expect(
        EmpleadosCache.clave(storeId: 'store-A', businessMode: 'food'),
        'cached_employees_store-A_food',
      );
      final prefs = await SharedPreferences.getInstance();
      final foodA = Empleado(
        id: 'c1',
        nombre: 'Food A',
        usuario: 'food_a',
        storeId: 'store-A',
        businessMode: 'food',
      );
      final retailA = Empleado(
        id: 'c2',
        nombre: 'Retail A',
        usuario: 'retail_a',
        storeId: 'store-A',
        businessMode: 'retail',
      );
      final foodB = Empleado(
        id: 'c3',
        nombre: 'Food B',
        usuario: 'food_b',
        storeId: 'store-B',
        businessMode: 'food',
      );

      await EmpleadosCache.guardar(
        storeId: 'store-A',
        businessMode: 'food',
        empleados: [foodA],
      );
      await EmpleadosCache.guardar(
        storeId: 'store-A',
        businessMode: 'retail',
        empleados: [retailA],
      );
      await EmpleadosCache.guardar(
        storeId: 'store-B',
        businessMode: 'food',
        empleados: [foodB],
      );

      expect(prefs.getString('cached_employees'), isNull);
      expect(prefs.getString('cached_employees_store-A_food'), isNotNull);
      expect(prefs.getString('cached_employees_store-A_retail'), isNotNull);
      expect(prefs.getString('cached_employees_store-B_food'), isNotNull);

      final leidoA = await EmpleadosCache.leer(
        storeId: 'store-A',
        businessMode: 'food',
      );
      expect(leidoA!.map((e) => e.nombre).toList(), ['Food A']);
      expect(
        await EmpleadosCache.leer(storeId: 'store-A', businessMode: 'retail'),
        isNotNull,
      );
      final leidoB = await EmpleadosCache.leer(
        storeId: 'store-B',
        businessMode: 'food',
      );
      expect(leidoB!.map((e) => e.nombre).toList(), ['Food B']);
      expect(
        await EmpleadosCache.leer(storeId: 'store-B', businessMode: 'hardware'),
        isNull,
      );

      // Un nuevo inicio de sesión/cambio de cuenta borra todas las cachés.
      await ApiConfig.saveSession(
        token: 't2',
        tienda: 'Ferretería B',
        role: 'owner',
        businessMode: 'hardware',
        storeId: 'store-B',
      );
      final restantes = prefs
          .getKeys()
          .where((k) => k.startsWith(EmpleadosCache.prefijo))
          .toList();
      expect(restantes, isEmpty);
      expect(
        EmpleadosCache.memoria(storeId: 'store-B', businessMode: 'food'),
        isNull,
      );

      await EmpleadosCache.guardar(
        storeId: 'store-B',
        businessMode: 'hardware',
        empleados: [foodB],
      );
      await ApiConfig.clearSession();
      expect(
        prefs.getKeys().where((k) => k.startsWith(EmpleadosCache.prefijo)),
        isEmpty,
      );
      expect(
        EmpleadosCache.memoria(storeId: 'store-B', businessMode: 'hardware'),
        isNull,
      );
    },
  );

  test('Cambiar de giro limpia empleados en memoria y en disco', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Comida A',
      role: 'owner',
      businessMode: 'food',
      storeId: 'store-A',
    );
    await EmpleadosCache.guardar(
      storeId: 'store-A',
      businessMode: 'food',
      empleados: const [
        Empleado(
          id: 'c1',
          nombre: 'Food A',
          usuario: 'food_a',
          storeId: 'store-A',
          businessMode: 'food',
        ),
      ],
    );
    expect(
      EmpleadosCache.memoria(storeId: 'store-A', businessMode: 'food'),
      isNotNull,
    );

    await ApiConfig.setBusinessMode('hardware');
    expect(
      EmpleadosCache.memoria(storeId: 'store-A', businessMode: 'food'),
      isNull,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith(EmpleadosCache.prefijo)),
      isEmpty,
    );
  });

  test('AnaquelesCache: clave por tienda y giro, sin mezclarse', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Ferretería A',
      role: 'owner',
      businessMode: 'hardware',
      storeId: 'store-A',
    );

    expect(
      AnaquelesCache.clave(storeId: 'store-A', businessMode: 'hardware'),
      'cached_hardware_shelves_store-A_hardware',
    );
    final prefs = await SharedPreferences.getInstance();
    await AnaquelesCache.guardar(
      storeId: 'store-A',
      businessMode: 'hardware',
      anaqueles: const [
        Anaquel(
          id: 's1',
          nombre: 'Plomería',
          codigo: 'A-1',
          descripcion: 'Codos y niples',
          productos: 2,
        ),
      ],
    );
    await AnaquelesCache.guardar(
      storeId: 'store-B',
      businessMode: 'hardware',
      anaqueles: const [Anaquel(id: 's2', nombre: 'Tornillería')],
    );

    expect(prefs.getString('cached_hardware_shelves'), isNull);
    expect(
      prefs.getString('cached_hardware_shelves_store-A_hardware'),
      contains('Plomería'),
    );
    expect(
      prefs.getString('cached_hardware_shelves_store-B_hardware'),
      contains('Tornillería'),
    );
    final leidos = await AnaquelesCache.leer(
      storeId: 'store-A',
      businessMode: 'hardware',
    );
    expect(leidos, hasLength(1));
    expect(leidos!.first.codigo, 'A-1');
    expect(leidos.first.productos, 2);
    // Otro giro no comparte la caché.
    expect(
      await AnaquelesCache.leer(storeId: 'store-A', businessMode: 'retail'),
      isNull,
    );

    // Cerrar sesión borra memoria y disco.
    await ApiConfig.clearSession();
    expect(
      prefs.getKeys().where((k) => k.startsWith(AnaquelesCache.prefijo)),
      isEmpty,
    );
    expect(
      AnaquelesCache.memoria(storeId: 'store-A', businessMode: 'hardware'),
      isNull,
    );

    // Cambiar de giro también limpia.
    await ApiConfig.saveSession(
      token: 't2',
      tienda: 'Ferretería A',
      role: 'owner',
      businessMode: 'hardware',
      storeId: 'store-A',
    );
    await AnaquelesCache.guardar(
      storeId: 'store-A',
      businessMode: 'hardware',
      anaqueles: const [Anaquel(id: 's3', nombre: 'Pintura')],
    );
    await ApiConfig.setBusinessMode('retail');
    expect(
      prefs.getKeys().where((k) => k.startsWith(AnaquelesCache.prefijo)),
      isEmpty,
    );
    expect(
      AnaquelesCache.memoria(storeId: 'store-A', businessMode: 'hardware'),
      isNull,
    );
  });

  testWidgets(
    'Empleados: pide fresco y usa caché solo de su tienda/giro sin conexión',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'has_seen_onboarding': true,
      });
      addTearDown(ApiConfig.clearSession);
      await ApiConfig.saveSession(
        token: 'test-token',
        tienda: 'Comida A',
        role: 'owner',
        employeeName: 'Dueño',
        businessMode: 'food',
        storeId: 'store-A',
      );
      await EmpleadosCache.guardar(
        storeId: 'store-A',
        businessMode: 'food',
        empleados: const [
          Empleado(
            id: 'c1',
            nombre: 'Guardado Food A',
            usuario: 'guardado_food',
            storeId: 'store-A',
            businessMode: 'food',
          ),
        ],
      );
      await EmpleadosCache.guardar(
        storeId: 'store-A',
        businessMode: 'retail',
        empleados: const [
          Empleado(
            id: 'c2',
            nombre: 'Guardado Retail A',
            usuario: 'guardado_retail',
            storeId: 'store-A',
            businessMode: 'retail',
          ),
        ],
      );
      await EmpleadosCache.guardar(
        storeId: 'store-B',
        businessMode: 'food',
        empleados: const [
          Empleado(
            id: 'c3',
            nombre: 'Guardado Food B',
            usuario: 'guardado_b',
            storeId: 'store-B',
            businessMode: 'food',
          ),
        ],
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var falla = true;
      var peticiones = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/employees')) {
          peticiones++;
          if (falla) {
            return http.Response(
              jsonEncode({'detail': 'Sin conexión'}),
              500,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode([
              {
                'id': 'f1',
                'name': 'Fresco Food A',
                'username': 'fresco_food',
                'role': 'cashier',
                'active': true,
                'store_id': 'store-A',
                'business_mode': 'food',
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
          home: EmpleadosScreen(api: api),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Primero intenta el servidor; sólo cae a la caché de SU tienda y giro.
      expect(peticiones, 1);
      expect(find.text('Guardado Food A'), findsOneWidget);
      expect(find.text('Guardado Retail A'), findsNothing);
      expect(find.text('Guardado Food B'), findsNothing);
      expect(find.textContaining('Sin conexión'), findsOneWidget);

      // Al reintentar con red vuelve a pedir fresco y actualiza la caché.
      falla = false;
      await tester.tap(find.byTooltip('Actualizar'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(peticiones, 2);
      expect(find.text('Fresco Food A'), findsOneWidget);
      expect(find.text('Guardado Food A'), findsNothing);
      expect(find.textContaining('Sin conexión'), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      final guardado =
          jsonDecode(prefs.getString('cached_employees_store-A_food')!) as List;
      expect(guardado.any((e) => e['name'] == 'Fresco Food A'), isTrue);
      expect(
        prefs.getString('cached_employees_store-A_retail'),
        contains('Guardado Retail A'),
      );
      expect(
        prefs.getString('cached_employees_store-B_food'),
        contains('Guardado Food B'),
      );
    },
  );

  testWidgets('Panel admin: tiendas, suspender, actividad y errores', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Administrador',
      role: 'superadmin',
      employeeName: 'Super Admin',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var tiendas = <Map<String, dynamic>>[
      {
        'id': 's1',
        'nombre': 'Tienda Uno',
        'status': 'active',
        'plan': 'pilot',
        'payment_status': 'paid',
        'paid_until': null,
        'last_sale_at': '2026-12-19T10:00:00Z',
        'last_sync_at': '2026-12-19T10:05:00Z',
        'productos': 3,
        'ventas': 5,
        'usuarios': 2,
      },
      {
        'id': 's2',
        'nombre': 'Tienda Dos',
        'status': 'suspended',
        'plan': 'monthly',
        'payment_status': 'overdue',
        'last_sale_at': null,
        'last_sync_at': null,
        'productos': 0,
        'ventas': 0,
        'usuarios': 1,
      },
    ];
    Map<String, dynamic>? estadoEnviado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/admin/stores')) {
        return http.Response(
          jsonEncode(tiendas),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.contains('/status')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        estadoEnviado = body;
        final id = path.split('/')[path.split('/').length - 2];
        final index = tiendas.indexWhere((t) => t['id'] == id);
        tiendas[index] = {...tiendas[index], 'status': body['status']};
        return http.Response(
          jsonEncode(tiendas[index]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/admin/audit-logs')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'a1',
              'store_id': 's1',
              'store_name': 'Tienda Uno',
              'actor_name': 'Dueño',
              'actor_role': 'owner',
              'action': 'update_price',
              'details': {'producto': 'Chicles', 'precio_nuevo': 12.5},
              'created_at': '2026-12-19T11:00:00Z',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/admin/errors')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'e1',
              'mensaje': 'Falla de prueba',
              'ruta': '/api/v1/productos',
              'metodo': 'POST',
              'detalle': 'trace',
              'created_at': '2026-12-19T12:00:00Z',
            },
          ]),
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
        home: AdminScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Panel de Administrador'), findsOneWidget);
    expect(find.text('Tienda Uno'), findsOneWidget);
    expect(find.text('Tienda Dos'), findsOneWidget);
    expect(find.text('Activa'), findsOneWidget);
    expect(find.text('Suspendida'), findsOneWidget);
    expect(find.text('Pagado'), findsOneWidget);
    expect(find.text('Vencido'), findsOneWidget);
    expect(find.text('Plan Piloto'), findsOneWidget);

    // Suspender la primera tienda -> PATCH.
    await tester.ensureVisible(find.text('Suspender').first);
    await tester.pump();
    await tester.tap(find.text('Suspender').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Suspender').last); // confirmación
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(estadoEnviado, isNotNull);
    expect(estadoEnviado!['status'], 'suspended');
    expect(find.text('Suspendida'), findsNWidgets(2));

    // Actividad.
    await tester.tap(find.text('Actividad'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Cambió precio'), findsOneWidget);
    expect(find.textContaining('Dueño'), findsWidgets);

    // Errores.
    await tester.tap(find.text('Errores'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Falla de prueba'), findsOneWidget);
    expect(find.textContaining('/api/v1/productos'), findsOneWidget);
  });

  testWidgets('La guía de 3 tarjetas sale solo la primera vez', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester, const DashboardScreen());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('1. Cobra fácil'), findsOneWidget);
    expect(
      find.textContaining('Busca por nombre, escanea el código'),
      findsOneWidget,
    );

    await tester.tap(find.text('Siguiente'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('2. Tu fiado seguro'), findsOneWidget);

    await tester.tap(find.text('Saltar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('has_seen_onboarding'), isTrue);
    expect(find.text('1. Cobra fácil'), findsNothing);
  });

  testWidgets('Modo Comida: pedido, cuenta abierta y cobro', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Taquería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'food',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ordenes = <Map<String, dynamic>>[];
    Map<String, dynamic>? pedidoEnviado;
    var checkoutLlamado = false;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/menu-items')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'm1',
              'name': 'Taco al pastor',
              'category': 'Platillos',
              'price': 18.0,
              'available': true,
              'modifier_groups': [],
            },
            {
              'id': 'm2',
              'name': 'Refresco',
              'category': 'Bebidas',
              'price': 20.0,
              'available': true,
              'modifier_groups': [],
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/open-orders')) {
        return http.Response(
          jsonEncode(ordenes),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/open-orders')) {
        pedidoEnviado = jsonDecode(request.body) as Map<String, dynamic>;
        final items = (pedidoEnviado!['items'] as List)
            .map((i) => Map<String, dynamic>.from(i as Map))
            .toList();
        final total = items.fold<double>(
          0,
          (suma, i) => suma + (i['quantity'] as num) * (i['price'] as num),
        );
        final orden = {
          'id': 'o1',
          'order_type': pedidoEnviado!['order_type'],
          'label': pedidoEnviado!['label'],
          'items': items,
          'kitchen_status': 'pending',
          'subtotal': total,
          'total': total,
          'created_by': 'Dueño',
          'created_at': '2026-12-19T10:00:00Z',
        };
        ordenes.add(orden);
        return http.Response(
          jsonEncode(orden),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/checkout')) {
        checkoutLlamado = true;
        ordenes.clear();
        return http.Response(
          jsonEncode({
            'status': 'paid',
            'order_id': 'o1',
            'invoice_id': 'i1',
            'folio': 'V-1',
            'total': 18.0,
            'cambio': 2.0,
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
        home: FoodScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Pedido'), findsOneWidget);
    expect(find.text('Cuentas'), findsOneWidget);
    expect(find.text('Cocina'), findsOneWidget);
    expect(find.text('Menú'), findsOneWidget);
    expect(find.text('Taco al pastor'), findsOneWidget);

    // Agregar un platillo al borrador y abrir la cuenta.
    await tester.tap(find.text('Taco al pastor'));
    await tester.pump();
    expect(find.text('Guardar pedido'), findsOneWidget);
    await tester.tap(find.text('Guardar pedido'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(find.byType(TextFormField).first, 'Mesa 5');
    await tester.ensureVisible(find.text('Abrir cuenta'));
    await tester.pump();
    await tester.tap(find.text('Abrir cuenta'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(pedidoEnviado, isNotNull);
    expect(pedidoEnviado!['order_type'], 'table');
    expect(pedidoEnviado!['label'], 'Mesa 5');
    expect((pedidoEnviado!['items'] as List).length, 1);

    // La cuenta aparece en Cuentas y se cobra.
    expect(find.text('Mesa 5'), findsOneWidget);
    await tester.ensureVisible(find.text('Cobrar').first);
    await tester.pump();
    await tester.tap(find.text('Cobrar').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.ensureVisible(find.textContaining('COBRAR '));
    await tester.pump();
    await tester.tap(find.textContaining('COBRAR '));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(checkoutLlamado, isTrue);
    expect(find.text('Mesa 5'), findsNothing);
  });

  testWidgets('Turno en Comida: abierto y cierre con diferencia de caja', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Taquería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'food',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? cierreEnviado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/shifts/current')) {
        return http.Response(
          jsonEncode({
            'id': 't1',
            'opened_by': 'Dueño',
            'closed_by': null,
            'opening_cash': 500.0,
            'expected_cash': 620.0,
            'actual_cash': null,
            'difference': null,
            'status': 'open',
            'ventas': 120.0,
            'cuentas': 2,
            'my_sales': 100.0,
            'my_orders': 1,
            'opened_at': '2026-12-19T16:00:00Z',
            'closed_at': null,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/close')) {
        cierreEnviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 't1',
            'opened_by': 'Dueño',
            'closed_by': 'Dueño',
            'opening_cash': 500.0,
            'expected_cash': 620.0,
            'actual_cash': 630.0,
            'difference': 10.0,
            'status': 'closed',
            'ventas': 120.0,
            'cuentas': 2,
            'my_sales': 100.0,
            'my_orders': 1,
            'opened_at': '2026-12-19T16:00:00Z',
            'closed_at': '2026-12-19T20:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/menu-items')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/open-orders')) {
        return http.Response(
          '[]',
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
        home: FoodScreen(api: api),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.textContaining('Turno abierto'), findsOneWidget);
    expect(find.textContaining('Vendido: \$120.00'), findsOneWidget);
    expect(find.textContaining('Esperado en caja'), findsWidgets);

    await tester.tap(find.text('Cerrar Turno').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('Esperado en caja: \$620.00'), findsWidgets);
    await tester.enterText(find.byType(TextFormField).last, '630');
    await tester.pump();
    expect(find.textContaining('Sobra \$10.00'), findsOneWidget);

    await tester.tap(find.text('Cerrar Turno').last);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(cierreEnviado, isNotNull);
    expect(cierreEnviado!['actual_cash'], 630);
    expect(find.textContaining('Sin turno abierto'), findsOneWidget);
    expect(find.textContaining('sobran \$10.00'), findsOneWidget);
  });

  testWidgets('Corte y Meseros: resumen, desglose y compartir', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Taquería Sol',
      role: 'owner',
      employeeName: 'Dueño',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? compartido;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/reportes/food-summary')) {
        return http.Response(
          jsonEncode({
            'range': 'day',
            'total_sales': 120.0,
            'orders_count': 2,
            'by_employee': [
              {'name': 'Dueño', 'orders': 1, 'total': 100.0},
              {'name': 'Ana', 'orders': 1, 'total': 20.0},
            ],
            'by_order_type': {'table': 100.0, 'takeout': 20.0, 'delivery': 0.0},
            'top_items': [
              {'name': 'Enchiladas', 'quantity': 2},
              {'name': 'Refresco', 'quantity': 1},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/shifts')) {
        return http.Response(
          jsonEncode([
            {
              'id': 't1',
              'status': 'closed',
              'opening_cash': 500.0,
              'expected_cash': 620.0,
              'actual_cash': 630.0,
              'difference': 10.0,
              'ventas': 120.0,
              'cuentas': 2,
              'opened_at': '2026-12-19T16:00:00Z',
              'closed_at': '2026-12-19T20:00:00Z',
            },
          ]),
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
        home: CorteMeserosScreen(
          api: api,
          onCompartir: (mensaje) {
            compartido = mensaje;
            return true;
          },
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('\$120.00'), findsOneWidget);
    expect(find.text('2 cuentas cerradas'), findsOneWidget);
    expect(find.text('Mesas'), findsOneWidget);
    expect(find.text('Domicilio'), findsOneWidget);
    expect(find.text('Ana'), findsOneWidget);
    expect(find.text('2 ×'), findsOneWidget);

    await tester.ensureVisible(find.text('Compartir corte por WhatsApp'));
    await tester.pump();
    await tester.tap(find.text('Compartir corte por WhatsApp'));
    await tester.pump();

    expect(compartido, isNotNull);
    expect(compartido, contains('Total vendido: \$120.00'));
    expect(compartido, contains('Ana: \$20.00'));
    expect(compartido, contains('Caja: sobran \$10.00'));
  });

  test('Cerrar sesión borra business_mode y el login lo sobrescribe', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.setBusinessMode('food');
    expect(ApiConfig.businessMode, 'food');

    // Logout: vuelve a retail y elimina la clave persistida.
    await ApiConfig.clearSession();
    expect(ApiConfig.businessMode, 'retail');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('business_mode'), isNull);

    // Una caché vieja en "food" no sobrevive a un login que dice retail.
    await ApiConfig.setBusinessMode('food');
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'X',
      businessMode: 'retail',
    );
    expect(ApiConfig.businessMode, 'retail');
    addTearDown(ApiConfig.clearSession);
  });

  testWidgets('Modo Comida muestra el tipo de negocio como solo lectura', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Taquería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'food',
    );
    addTearDown(ApiConfig.clearSession);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/menu-items') || path.endsWith('/open-orders')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: FoodScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Ya no se puede cambiar de modo desde Ajustes: solo se muestra.
    expect(find.text('Tipo de negocio: Comida'), findsOneWidget);
    expect(find.textContaining('Cambiar a Modo'), findsNothing);
  });

  testWidgets('Idiomas es/en/ur y RTL para urdu', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(() async {
      await AppSettings.configure(
        language: 'es',
        currencyCode: 'MXN',
        currencySymbol: r'$',
        countryPhoneCode: '52',
        timezone: 'America/Mexico_City',
      );
    });

    expect(AppStrings.of('cobrar', 'es'), 'COBRAR');
    expect(AppStrings.of('cobrar', 'en'), 'CHARGE');
    expect(AppStrings.of('cobrar', 'ur'), 'وصولی کریں');

    await AppSettings.configure(language: 'ur');
    expect(AppSettings.esRtl, isTrue);
    expect(AppSettings.direccion, TextDirection.rtl);

    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ur'),
        builder: (context, child) => Directionality(
          textDirection: AppSettings.direccion,
          child: child ?? const SizedBox.shrink(),
        ),
        home: const LoginScreen(),
      ),
    );
    await tester.pump();

    // RTL aplicado y textos en urdu.
    final direction = Directionality.of(tester.element(find.byType(Form)));
    expect(direction, TextDirection.rtl);
    expect(find.text('صارف'), findsOneWidget);
    expect(find.text('پاس ورڈ'), findsOneWidget);
    expect(find.text('پینل میں داخل ہوں'), findsOneWidget);

    // Con inglés vuelve a LTR.
    await AppSettings.configure(language: 'en');
    expect(AppSettings.direccion, TextDirection.ltr);
  });

  test('formatMoney usa el símbolo de la tienda (Rs, \$)', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AppSettings.configure(currencySymbol: r'$');
    expect(formatMoney(1250), r'$1,250.00');
    await AppSettings.configure(currencySymbol: 'Rs');
    expect(formatMoney(1250), 'Rs 1,250.00');
    await AppSettings.configure(currencySymbol: r'$');
  });

  test('WhatsApp usa la lada del país configurado', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AppSettings.configure(countryPhoneCode: '92');
    expect(AppSettings.telefonoCompleto('300 1234567'), '923001234567');
    expect(AppSettings.telefonoCompleto('0300-1234567'), '923001234567');
    await AppSettings.configure(countryPhoneCode: '52');
    expect(AppSettings.telefonoCompleto('5512345678'), '525512345678');
  });

  test('Activación por WhatsApp usa el número real y codifica el texto', () {
    expect(kNumeroSoporteWhatsApp, '524951037492');
    const mensaje = 'Hola, quiero activar el plan Anual (ID: store-9)';
    final enlace = enlaceWhatsApp(mensaje, telefono: kNumeroSoporteWhatsApp);
    expect(
      enlace,
      'https://wa.me/524951037492?text=${Uri.encodeComponent(mensaje)}',
    );
    expect(enlace, isNot(contains(' ')));
    expect(enlace, isNot(contains('+')));
  });

  testWidgets('La sección de productos cambia con el idioma', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);
    addTearDown(() => AppSettings.configure(language: 'es'));

    await AppSettings.configure(language: 'en');
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pump(tester, const DashboardScreen());
    await tester.pump(const Duration(seconds: 1));

    // Título del panel y botón principal en inglés.
    expect(find.text('Products'), findsWidgets);
    expect(find.text('PRODUCTS'), findsOneWidget);
    expect(find.text('Productos'), findsNothing);
    expect(find.textContaining('units in stock'), findsOneWidget);

    // En producción el ValueListenableBuilder raíz reconstruye la app;
    // aquí se vuelve a montar para simular ese rebuild.
    await AppSettings.configure(language: 'es');
    await _pump(tester, const DashboardScreen());
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Productos'), findsWidgets);
  });

  test('Las alertas se traducen por texto y por prefijo', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(() => AppSettings.configure(language: 'es'));

    await AppSettings.configure(language: 'en');
    expect(
      AppSettings.traducirLibre('Tu sesión expiró. Inicia sesión de nuevo.'),
      'Your session expired. Please log in again.',
    );
    expect(
      AppSettings.traducirLibre('Movido a Coca-Cola'),
      'Moved to Coca-Cola',
    );
    // Sin traducción conocida se conserva el original.
    expect(
      AppSettings.traducirLibre('Mensaje no traducido'),
      'Mensaje no traducido',
    );

    await AppSettings.configure(language: 'ur');
    expect(
      AppSettings.traducirLibre(
        'Sin internet. Revisa tu conexión e intenta de nuevo.',
      ),
      'انٹرنیٹ نہیں۔ کنکشن چیک کریں اور دوبارہ کوشش کریں۔',
    );
    await AppSettings.configure(language: 'es');
    expect(
      AppSettings.traducirLibre('Movido a Coca-Cola'),
      'Movido a Coca-Cola',
    );
  });

  testWidgets('La luna abre el acceso de administrador (solo superadmin)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.clearSession();
    addTearDown(ApiConfig.clearSession);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/auth/login')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final esSuper = body['username'] == 'super';
        return http.Response(
          jsonEncode({
            'access_token': 'token',
            'token_type': 'bearer',
            'tienda': esSuper ? 'Administrador Global' : 'Mi Tienda',
            'role': esSuper ? 'superadmin' : 'owner',
            'employee_name': esSuper ? 'Super Admin' : 'Dueño',
            'business_mode': 'retail',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/admin/stores')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: LoginScreen(api: ApiService(client: client)),
      ),
    );
    await tester.pump();

    await tester.tap(find.byType(MarcaIcono).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Acceso de administrador'), findsOneWidget);

    final dialog = find.byType(Dialog);
    Finder campos() =>
        find.descendant(of: dialog, matching: find.byType(TextFormField));

    // Un dueño NO entra por aquí.
    await tester.enterText(campos().at(0), 'admin');
    await tester.enterText(campos().at(1), 'clave');
    await tester.tap(find.text('Entrar como administrador'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.text('Esta cuenta no tiene acceso de administrador.'),
      findsOneWidget,
    );
    expect(find.byType(AdminScreen), findsNothing);

    // El superadmin sí entra al panel.
    await tester.enterText(campos().at(0), 'super');
    await tester.enterText(campos().at(1), 'clave-super');
    await tester.tap(find.text('Entrar como administrador'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(AdminScreen), findsOneWidget);
  });

  test('El catálogo local encuentra por variantes del código de barras', () {
    final productos = [
      Producto.fromJson({
        'id': 'p1',
        'nombre': 'Refresco',
        'codigo_barras': '036000291452',
        'cantidad': 5,
        'precio_venta': 10,
      }),
    ];
    expect(searchLocalCatalog(productos, '0036000291452')?.nombre, 'Refresco');
    expect(
      searchLocalCatalog(productos, ' 036000 291452 ')?.nombre,
      'Refresco',
    );
    expect(searchLocalCatalog(productos, '9999999999999'), isNull);
  });

  testWidgets('Pistola HID: el código llega al listener y limpia el buffer', (
    tester,
  ) async {
    final leidos = <String>[];
    await _pump(
      tester,
      Scaffold(
        body: HidScannerListener(
          onScanned: leidos.add,
          child: const SizedBox(height: 40),
        ),
      ),
    );
    await tester.pump();

    final campo = find.byType(TextField);
    expect(campo, findsOneWidget);
    await tester.enterText(campo, '7501055300011');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(leidos, ['7501055300011']);
    final controller = tester.widget<TextField>(campo).controller!;
    expect(controller.text, isEmpty);
  });

  test('Resolución de dictado: agrega claros y sugiere ambiguos', () {
    final productos = [
      Producto.fromJson({
        'id': 'p1',
        'nombre': 'Doritos Nacho',
        'cantidad': 10,
        'precio_venta': 15,
      }),
      Producto.fromJson({
        'id': 'p2',
        'nombre': 'Coca-Cola 600ml',
        'cantidad': 10,
        'precio_venta': 20,
      }),
      Producto.fromJson({
        'id': 'p3',
        'nombre': 'Coca-Cola 2L',
        'cantidad': 10,
        'precio_venta': 35,
      }),
      Producto.fromJson({
        'id': 'p4',
        'nombre': 'Sabritas Original',
        'cantidad': 10,
        'precio_venta': 18,
      }),
    ];

    // Coincidencia clara: se agrega sola con su cantidad.
    final claro = resolverDictadoVoz('dos doritos', productos);
    expect(claro.agregar.single.producto.nombre, 'Doritos Nacho');
    expect(claro.agregar.single.cantidad, 2);
    expect(claro.sugerencias, isEmpty);

    // Término genérico: no agrega, sugiere opciones.
    final ambiguo = resolverDictadoVoz('una coca', productos);
    expect(ambiguo.agregar, isEmpty);
    expect(ambiguo.sugerencias.single.consulta, 'coca');
    expect(ambiguo.sugerencias.single.opciones.length, 2);
    expect(ambiguo.sugerencias.single.cantidad, 1);

    // Desconocido: se lista aparte.
    final desconocido = resolverDictadoVoz('un unicornio', productos);
    expect(desconocido.noEncontrados.single.texto, 'unicornio');

    final cands = coincidenciasProducto('coca', productos);
    expect(cands.length, 2);
    expect(cands.first.puntaje, greaterThanOrEqualTo(cands.last.puntaje));
  });

  test('Dictado de producto: fonética y todos los campos', () {
    final productos = [
      Producto.fromJson({
        'id': 'p5',
        'nombre': 'Vidrio templado',
        'cantidad': 3,
        'precio_venta': 50,
      }),
    ];
    // "video" suena parecido a "Vidrio": clave fonética.
    expect(
      buscarProductoDictado('video', productos)?.nombre,
      'Vidrio templado',
    );

    final d1 = parseProductDictation('coca cola precio 20 cantidad 5');
    expect(d1.nombre, 'coca cola');
    expect(d1.precio, 20);
    expect(d1.cantidad, 5);

    final d2 = parseProductDictation('sabritas veinte pesos cinco piezas');
    expect(d2.nombre, 'sabritas');
    expect(d2.precio, 20);
    expect(d2.cantidad, 5);

    final d3 = parseProductDictation(
      'vidrio codigo 7501055300011 categoria focos',
      categorias: ['Focos', 'Bebidas'],
    );
    expect(d3.codigoBarras, '7501055300011');
    expect(d3.categoria, 'Focos');
    expect(d3.nombre, 'vidrio');

    final d4 = parseProductDictation('refresco');
    expect(d4.nombre, 'refresco');
    expect(d4.precio, isNull);
    expect(d4.cantidad, isNull);
  });

  test('Parser de voz: cantidades, separadores y coincidencia flexible', () {
    final productos = [
      Producto.fromJson({
        'id': 'p1',
        'nombre': 'Doritos Nacho',
        'cantidad': 10,
        'precio_venta': 15,
      }),
      Producto.fromJson({
        'id': 'p2',
        'nombre': 'Coca-Cola 600ml',
        'cantidad': 10,
        'precio_venta': 20,
      }),
      Producto.fromJson({
        'id': 'p3',
        'nombre': 'Sabritas',
        'cantidad': 10,
        'precio_venta': 18,
      }),
      Producto.fromJson({
        'id': 'p4',
        'nombre': 'Huevo blanco',
        'cantidad': 10,
        'precio_venta': 40,
      }),
    ];

    final r = parseVoiceOrder('dos doritos y una coca', productos);
    expect(r.items.length, 2);
    expect(r.items[0].cantidad, 2);
    expect(r.items[0].producto.nombre, 'Doritos Nacho');
    expect(r.items[1].cantidad, 1);
    expect(r.items[1].producto.nombre, 'Coca-Cola 600ml');
    expect(r.total, 2 * 15 + 20);

    // Plural y tamaño ("600" contra "600ml").
    final talla = parseVoiceOrder('una coca 600', productos);
    expect(talla.items.single.producto.nombre, 'Coca-Cola 600ml');

    final media = parseVoiceOrder('media docena de huevos', productos);
    expect(media.items.single.cantidad, 6);
    expect(media.items.single.producto.nombre, 'Huevo blanco');

    final digitos = parseVoiceOrder('3 sabritas, 2 doritos', productos);
    expect(digitos.items.length, 2);
    expect(digitos.items.first.cantidad, 3);

    final ingles = parseVoiceOrder('two cocas and one sabritas', productos);
    expect(ingles.items.length, 2);

    final noEsta = parseVoiceOrder('un unicornio', productos);
    expect(noEsta.items, isEmpty);
    expect(noEsta.noEncontrados.single.texto, 'unicornio');
    expect(noEsta.noEncontrados.single.cantidad, 1);
  });

  test('parseProductoVoz envía el texto y devuelve los campos', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/voice/parse-product')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'name': 'Sabritas Adobadas',
            'category': 'Botanas',
            'price': 18.0,
            'quantity': 12,
            'specifications': 'Bolsa mediana',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    final datos = await api.parseProductoVoz(
      'doce sabritas adobadas a dieciocho',
      categorias: ['Botanas', 'Bebidas'],
    );

    expect(enviado!['text'], 'doce sabritas adobadas a dieciocho');
    expect(enviado!['categories'], ['Botanas', 'Bebidas']);
    expect(datos['name'], 'Sabritas Adobadas');
    expect(datos['category'], 'Botanas');
    expect(datos['price'], 18.0);
    expect(datos['quantity'], 12);
  });

  test('Cuenta.ordenar por nombre y por importe', () {
    final cuenta = Cuenta();
    final zeta = Producto.fromJson({
      'id': 'a',
      'nombre': 'Zeta',
      'cantidad': 5,
      'precio_venta': 30,
    });
    final alfa = Producto.fromJson({
      'id': 'b',
      'nombre': 'Alfa',
      'cantidad': 5,
      'precio_venta': 10,
    });
    cuenta.agregar(zeta);
    cuenta.agregar(alfa);

    cuenta.ordenar('name');
    expect(cuenta.items.map((i) => i.producto.nombre).toList(), [
      'Alfa',
      'Zeta',
    ]);

    cuenta.ordenar('price');
    expect(cuenta.items.map((i) => i.producto.nombre).toList(), [
      'Zeta',
      'Alfa',
    ]);
  });

  test('AssistantResponse interprets actions and defaults', () {
    final respuesta = AssistantResponse.fromJson({
      'reply': 'Listo',
      'actions': [
        {'type': 'add_to_cart', 'product_query': 'coca', 'quantity': 2},
        {
          'type': 'update_price',
          'new_price': 15,
          'requires_confirmation': true,
        },
      ],
    });
    expect(respuesta.reply, 'Listo');
    expect(respuesta.actions.length, 2);
    expect(respuesta.actions[0].type, 'add_to_cart');
    expect(respuesta.actions[0].quantity, 2);
    expect(respuesta.actions[1].newPrice, 15);
    expect(respuesta.actions[1].requiresConfirmation, isTrue);
  });

  testWidgets('La burbuja del asistente ejecuta acciones del carrito', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
    addTearDown(ApiConfig.clearSession);
    final navigatorKey = GlobalKey<NavigatorState>();
    final cuenta = Cuenta();
    final zeta = Producto.fromJson({
      'id': 'a',
      'nombre': 'Zeta',
      'cantidad': 5,
      'precio_venta': 30,
    });
    final alfa = Producto.fromJson({
      'id': 'b',
      'nombre': 'Alfa',
      'cantidad': 5,
      'precio_venta': 10,
    });
    cuenta.agregar(zeta);
    cuenta.agregar(alfa);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/assistant/command')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'reply': 'Listo',
            'actions': [
              {'type': 'sort_cart', 'sort_by': 'name'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    AssistantBridge.instance.registrar(
      'prueba',
      AssistantContexto(
        cuenta: cuenta,
        catalogo: () => [zeta, alfa],
        api: api,
        refrescar: () {},
      ),
    );
    addTearDown(() => AssistantBridge.instance.desregistrar('prueba'));

    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            AssistantFloatingBubble(navigatorKey: navigatorKey),
          ],
        ),
        home: const Scaffold(body: Text('inicio')),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('assistant-bubble-face')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Círculo grande centrado (sin BottomSheet): diámetro según lado menor
    // (800x1000 -> tope 300) con rostro protagonista, botón Hablar y texto.
    expect(find.byKey(const ValueKey('assistant-panel')), findsOneWidget);
    expect(
      tester
          .getSize(find.byKey(const ValueKey('assistant-circle-expandido')))
          .width,
      closeTo(300, 1),
    );
    expect(find.byKey(const ValueKey('assistant-backdrop')), findsOneWidget);
    expect(find.byKey(const ValueKey('assistant-face-idle')), findsOneWidget);
    expect(find.text('Hablar'), findsOneWidget);
    expect(find.text('Agregar producto'), findsNothing);
    expect(find.text('Ordenar carrito'), findsNothing);
    expect(find.text('Escanear nota'), findsNothing);

    await tester.enterText(
      find.byType(TextField).last,
      '  ordena por nombre  ',
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['text'], 'ordena por nombre');
    expect(enviado!['context']['mode'], 'tienda');
    expect(cuenta.items.map((i) => i.producto.nombre).toList(), [
      'Alfa',
      'Zeta',
    ]);
  });

  testWidgets('La burbuja IA previsualiza y guarda una ráfaga editable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Test',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);

    final navigatorKey = GlobalKey<NavigatorState>();
    final cuenta = Cuenta();
    Map<String, dynamic>? agenteBody;
    Map<String, dynamic>? confirmBody;
    var comandoLlamado = false;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/voice/agent')) {
        agenteBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'reply': 'Detecté 4 registros',
            'actions': [
              {
                'type': 'create_product',
                'payload': {
                  'name': 'Coca-Cola 600',
                  'quantity': 10,
                  'price': 18,
                  'unit': 'pza',
                },
                'missing_fields': [],
              },
              {
                'type': 'create_product',
                'payload': {
                  'name': 'Galletas Marías',
                  'quantity': 8,
                  'price': null,
                  'unit': 'pza',
                },
                'missing_fields': ['price'],
              },
              {
                'type': 'create_product',
                'payload': {'name': 'Arroz 1 kg', 'quantity': 5, 'price': 28},
                'missing_fields': [],
              },
              {
                'type': 'create_product',
                'payload': {'name': 'Aceite', 'quantity': 3, 'price': 45},
                'missing_fields': [],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/voice/agent/confirm')) {
        confirmBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'saved_count': 3,
            'message': 'Listo: 3 registros guardados.',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/assistant/command')) {
        comandoLlamado = true;
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);

    AssistantBridge.instance.registrar(
      'rafaga',
      AssistantContexto(
        cuenta: cuenta,
        catalogo: () => const [],
        api: api,
        refrescar: () {},
      ),
    );
    addTearDown(() => AssistantBridge.instance.desregistrar('rafaga'));

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            AssistantFloatingBubble(navigatorKey: navigatorKey),
          ],
        ),
        home: const Scaffold(body: Text('inicio')),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(
      find.byType(TextField).last,
      '10 cocas a 18, 8 galletas a 20, 5 arroz a 28, 3 aceite a 45',
    );
    await tester.pump();
    // Enviar por la acción del teclado evita que la burbuja flotante tape
    // el ícono en pantallas pequeñas.
    await tester.testTextInput.receiveAction(TextInputAction.send);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(agenteBody, isNotNull);
    expect(comandoLlamado, isFalse);
    expect(find.byKey(const ValueKey('assistant-face-done')), findsOneWidget);
    expect(agenteBody!['message'], contains('10 cocas'));
    expect(find.text('Detecté 4 registros'), findsOneWidget);
    expect(find.text('Acciones a ejecutar (4)'), findsOneWidget);

    // El precio faltante se resalta en ámbar.
    final precioFaltante = tester.widget<TextField>(
      find.byKey(const ValueKey('lote-precio-1')),
    );
    expect(
      precioFaltante.decoration!.fillColor,
      AppTheme.acentoHardware.withValues(alpha: 0.12),
    );

    // Edita nombre/precio y quita el cuarto registro.
    await tester.ensureVisible(find.byKey(const ValueKey('lote-nombre-0')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('lote-nombre-0')),
      'Coca editada',
    );
    await tester.enterText(find.byKey(const ValueKey('lote-precio-1')), '21');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('lote-quitar-3')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('lote-quitar-3')));
    await tester.pump();
    expect(find.text('Acciones a ejecutar (3)'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('lote-guardar')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('lote-guardar')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(confirmBody, isNotNull);
    final acciones = (confirmBody!['actions'] as List)
        .cast<Map<String, dynamic>>();
    expect(acciones, hasLength(3));
    expect(acciones[0]['payload']['name'], 'Coca editada');
    expect(acciones[1]['payload']['price'], 21);
    expect(find.text('Listo: 3 registros guardados.'), findsOneWidget);
  });

  testWidgets('La burbuja muestra rostro de error y mensaje legible del 400', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Test',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);

    final navigatorKey = GlobalKey<NavigatorState>();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/voice/agent')) {
        return http.Response(
          jsonEncode({
            'detail': "El campo 'text' está vacío. Intenta de nuevo.",
            'field': 'text',
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);
    AssistantBridge.instance.registrar(
      'error',
      AssistantContexto(
        cuenta: Cuenta(),
        catalogo: () => const [],
        api: api,
        refrescar: () {},
      ),
    );
    addTearDown(() => AssistantBridge.instance.desregistrar('error'));

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            AssistantFloatingBubble(navigatorKey: navigatorKey),
          ],
        ),
        home: const Scaffold(body: Text('inicio')),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).last, 'algo');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('assistant-face-error')), findsOneWidget);
    expect(
      find.text("El campo 'text' está vacío. Intenta de nuevo."),
      findsOneWidget,
    );
  });

  testWidgets('La burbuja calcula sin confirmación y conserva historial', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Test',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);

    final navigatorKey = GlobalKey<NavigatorState>();
    final cuerpos = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/voice/agent')) {
        cuerpos.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (cuerpos.length == 1) {
          return http.Response(
            jsonEncode({
              'reply': '120 + 45 + 30 = 195',
              'needs_clarification': false,
              'actions': [
                {
                  'type': 'calculate',
                  'summary': '120 + 45 + 30 = 195',
                  'expression': '120 + 45 + 30',
                  'result': 195,
                  'payload': {},
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'reply': '195 + 25 = 220',
            'needs_clarification': false,
            'actions': [
              {
                'type': 'calculate',
                'summary': '195 + 25 = 220',
                'expression': '195 + 25',
                'result': 220,
                'payload': {},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);
    AssistantBridge.instance.registrar(
      'calc',
      AssistantContexto(
        cuenta: Cuenta(),
        catalogo: () => const [],
        api: api,
        refrescar: () {},
      ),
    );
    addTearDown(() => AssistantBridge.instance.desregistrar('calc'));

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            AssistantFloatingBubble(navigatorKey: navigatorKey),
          ],
        ),
        home: const Scaffold(body: Text('inicio')),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(
      find.byType(TextField).last,
      'cuánto es 120 + 45 + 30',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.send);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('assistant-calc-result')), findsOneWidget);
    expect(find.text('120 + 45 + 30'), findsOneWidget);
    expect(find.text('195'), findsOneWidget);
    expect(find.byKey(const ValueKey('action-preview-card')), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'ahora súmale 25');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.send);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(cuerpos, hasLength(2));
    expect(cuerpos[0]['message'], 'cuánto es 120 + 45 + 30');
    expect(cuerpos[0]['history'], isEmpty);
    final historial = (cuerpos[1]['history'] as List)
        .cast<Map<String, dynamic>>();
    expect(historial, isNotEmpty);
    expect(historial.first['role'], 'user');
    expect(historial.first['content'], 'cuánto es 120 + 45 + 30');
    expect(historial.any((m) => m['role'] == 'assistant'), isTrue);
    expect(find.text('195 + 25'), findsOneWidget);
    expect(find.text('220'), findsOneWidget);
  });

  testWidgets(
    'La burbuja abre en vista previa y muestra SubscriptionModal ante 402',
    (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await ApiConfig.saveSession(
        token: 'test-token',
        tienda: 'Test',
        role: 'owner',
        businessMode: 'retail',
        storeId: 's1',
        subscriptionStatus: 'preview',
      );
      addTearDown(ApiConfig.clearSession);

      final navigatorKey = GlobalKey<NavigatorState>();
      var confirmado = false;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'POST' && path.endsWith('/voice/agent')) {
          return http.Response(
            jsonEncode({
              'reply': 'Preparé 1 acción.',
              'actions': [
                {
                  'type': 'create_product',
                  'summary': 'Crear producto: Agua 1 L',
                  'payload': {
                    'name': 'Agua 1 L',
                    'quantity': 6,
                    'price': 12,
                    'unit': 'pza',
                  },
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'POST' && path.endsWith('/voice/agent/confirm')) {
          confirmado = true;
          return http.Response(
            jsonEncode({
              'detail': 'subscription_required',
              'status': 'preview',
            }),
            402,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });
      final api = ApiService(client: client);
      AssistantBridge.instance.registrar(
        'preview',
        AssistantContexto(
          cuenta: Cuenta(),
          catalogo: () => const [],
          api: api,
          refrescar: () {},
        ),
      );
      addTearDown(() => AssistantBridge.instance.desregistrar('preview'));

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigatorKey,
          theme: AppTheme.dark(),
          builder: (context, child) => Stack(
            children: [
              child ?? const SizedBox.shrink(),
              AssistantFloatingBubble(navigatorKey: navigatorKey),
            ],
          ),
          home: const Scaffold(body: Text('inicio')),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('assistant-panel')), findsOneWidget);

      await tester.enterText(find.byType(TextField).last, '6 aguas a 12');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.send);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('action-preview-card')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('lote-guardar')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('lote-guardar')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(confirmado, isTrue);
      expect(find.byType(SubscriptionModal), findsOneWidget);
    },
  );

  testWidgets('AssistantFace expone todos sus estados visuales', (
    tester,
  ) async {
    for (final estado in AssistantFaceState.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Center(child: AssistantFace(state: estado)),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(ValueKey('assistant-face-${estado.name}')),
        findsOneWidget,
      );
    }
  });

  test(
    'transcribirAudio envía Content-Type de audio y recorta el texto',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await ApiConfig.saveSession(token: 'test-token', tienda: 'Test');
      addTearDown(ApiConfig.clearSession);

      http.Request? capturado;
      final client = MockClient((request) async {
        capturado = request;
        return http.Response(
          jsonEncode({'text': '  hola mundo  '}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final api = ApiService(client: client);
      final texto = await api.transcribirAudio(
        [1, 2, 3, 4],
        language: 'es',
        nombreArchivo: 'dictado.m4a',
      );
      expect(texto, 'hola mundo');
      expect(capturado, isNotNull);
      expect(
        capturado!.headers['content-type'],
        startsWith('multipart/form-data;'),
      );
      final cuerpo = utf8.decode(capturado!.bodyBytes, allowMalformed: true);
      final cuerpoMin = cuerpo.toLowerCase();
      expect(cuerpo, contains('filename="dictado.m4a"'));
      expect(cuerpoMin, contains('content-type: audio/mp4'));
    },
  );

  test('crearAnaquel en vista previa superadmin anuncia el giro', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);
    ApiConfig.setPreviewBusinessMode('hardware');
    expect(ApiConfig.previewBusinessMode, 'hardware');

    http.Request? capturado;
    final client = MockClient((request) async {
      capturado = request;
      return http.Response(
        jsonEncode({
          'id': 'sh1',
          'name': 'Tornillería',
          'code': 'B-2',
          'description': null,
          'sort_order': 0,
          'product_count': 0,
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiService(client: client);
    final anaquel = await api.crearAnaquel(
      '  Tornillería  ',
      codigo: ' B-2 ',
      descripcion: '  ',
    );
    expect(anaquel.nombre, 'Tornillería');
    expect(capturado, isNotNull);
    expect(capturado!.headers['x-malife-preview-mode'], 'hardware');
    final body = jsonDecode(capturado!.body) as Map<String, dynamic>;
    expect(body['nombre'], 'Tornillería');
    expect(body['code'], 'B-2');
    expect(body.containsKey('store_id'), isFalse);
    expect(body.containsKey('business_mode'), isFalse);
    expect(body.containsKey('sort_order'), isFalse);
  });

  test('Edad del ganado en años, meses y días', () {
    expect(
      edadTexto(DateTime(2025, 9, 21), hasta: DateTime(2026, 12, 21)),
      '1 año, 3 meses',
    );
    expect(
      edadTexto(DateTime(2026, 8, 21), hasta: DateTime(2026, 12, 21)),
      '4 meses',
    );
    expect(
      edadTexto(DateTime(2026, 12, 19), hasta: DateTime(2026, 12, 21)),
      '2 días',
    );
  });

  testWidgets('Rancho: tarjetas, finalizado y pastura con alerta', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    double? deltaEnviado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        final estado = request.url.queryParameters['status'];
        final lista = <Map<String, dynamic>>[
          {
            'id': 'a1',
            'tag_id': 'M-001',
            'species': 'Borrego',
            'breed': 'Pelibuey',
            'weight_kg': 45.5,
            'birth_date': '2024-01-15T00:00:00Z',
            'status': 'active',
            'sex': 'female',
            'offspring_count': 2,
          },
          {
            'id': 'a2',
            'tag_id': 'V-010',
            'species': 'Vaca',
            'breed': 'Holstein',
            'weight_kg': 480,
            'birth_date': '2020-05-01T00:00:00Z',
            'status': 'sold',
            'sale_price': 1200,
            'sold_at': '2026-12-01T00:00:00Z',
            'buyer_name': 'Don Luis',
            'sex': 'female',
            'offspring_count': 0,
          },
        ];
        final filtrada = estado == null
            ? lista
            : lista.where((a) => a['status'] == estado).toList();
        return http.Response(
          jsonEncode(filtrada),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/ranch-supplies')) {
        return http.Response(
          jsonEncode([
            {
              'id': 's1',
              'name': 'Paca de alfalfa',
              'category': 'Pastura',
              'quantity': 1,
              'unit': 'paca',
              'min_stock': 2,
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.contains('/ranch-supplies/')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        deltaEnviado = (body['delta'] as num?)?.toDouble();
        return http.Response(
          jsonEncode({
            'id': 's1',
            'name': 'Paca de alfalfa',
            'category': 'Pastura',
            'quantity': 2,
            'unit': 'paca',
            'min_stock': 2,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: RanchoScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('M-001'), findsOneWidget);
    expect(find.text('Borrego · Pelibuey'), findsOneWidget);
    expect(find.text('45.5 kg'), findsOneWidget);
    expect(find.text('2 crías'), findsOneWidget);

    // Pastura con alerta y ajuste rápido.
    // Pestaña Ventas con la venta del animal vendido.
    await tester.tap(find.text('Ventas'));
    await tester.pump();
    expect(find.text('TOTAL VENDIDO'), findsOneWidget);
    expect(find.text('\$1,200.00'), findsWidgets);
    expect(find.textContaining('1 animales vendidos'), findsOneWidget);
    expect(find.textContaining('Don Luis'), findsOneWidget);

    await tester.tap(find.text('Pastura'));
    await tester.pump();
    expect(find.text('Paca de alfalfa'), findsOneWidget);
    expect(find.textContaining('¡falta surtir!'), findsOneWidget);

    await tester.tap(find.text('+ Surtir'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(deltaEnviado, 1);
  });

  testWidgets('Rancho: familia con padres, crías y navegación', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'livestock',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final laBlanca = {
      'id': 'a1',
      'tag_id': 'La Blanca',
      'species': 'Borrego',
      'breed': 'Pelibuey',
      'weight_kg': 45.5,
      'status': 'active',
      'sex': 'female',
      'offspring_count': 1,
    };
    final elRey = {
      'id': 'a2',
      'tag_id': 'El Rey',
      'species': 'Borrego',
      'breed': 'Dorper',
      'weight_kg': 60,
      'status': 'active',
      'sex': 'male',
      'offspring_count': 1,
    };
    final cria = {
      'id': 'c1',
      'tag_id': 'C-1',
      'species': 'Borrego',
      'breed': 'Pelibuey',
      'sex': 'female',
      'birth_date': '2025-01-01T00:00:00Z',
      'status': 'active',
      'weight_kg': 12,
    };

    final consultas = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        return http.Response(
          jsonEncode([laBlanca, elRey]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/ranch-supplies')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/livestock/a1/lineage')) {
        consultas.add('a1');
        return http.Response(
          jsonEncode({
            'animal': laBlanca,
            'mother': null,
            'father': {
              'id': 'a2',
              'tag_id': 'El Rey',
              'species': 'Borrego',
              'breed': 'Dorper',
              'sex': 'male',
              'status': 'active',
            },
            'offspring': [cria],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/livestock/c1/lineage')) {
        consultas.add('c1');
        return http.Response(
          jsonEncode({
            'animal': cria,
            'mother': {
              'id': 'a1',
              'tag_id': 'La Blanca',
              'species': 'Borrego',
              'breed': 'Pelibuey',
              'sex': 'female',
              'status': 'active',
            },
            'father': {
              'id': 'a2',
              'tag_id': 'El Rey',
              'species': 'Borrego',
              'breed': 'Dorper',
              'sex': 'male',
              'status': 'active',
            },
            'offspring': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: RanchoScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('Ver familia / crías').first);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Familia de La Blanca'), findsOneWidget);
    expect(find.text('Madre: No registrado'), findsOneWidget);
    expect(find.textContaining('Padre: El Rey'), findsOneWidget);
    expect(find.text('CRÍAS REGISTRADAS'), findsOneWidget);
    expect(find.text('C-1 · 12.0 kg'), findsOneWidget);
    expect(find.textContaining('Hembra'), findsWidgets);
    expect(find.textContaining('Activo'), findsOneWidget);

    // Tocar la cría abre su propia familia con los padres ya resueltos.
    await tester.tap(find.text('C-1 · 12.0 kg'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Familia de C-1'), findsOneWidget);
    expect(find.textContaining('Madre: La Blanca'), findsOneWidget);
    expect(find.textContaining('Padre: El Rey'), findsWidgets);
    expect(consultas, ['a1', 'c1']);
  });

  testWidgets('Rancho: linaje en el formulario con selectores filtrados', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'livestock',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'a1',
              'tag_id': 'La Blanca',
              'species': 'Borrego',
              'breed': 'Pelibuey',
              'status': 'active',
              'sex': 'female',
            },
            {
              'id': 'a2',
              'tag_id': 'El Rey',
              'species': 'Borrego',
              'breed': 'Dorper',
              'status': 'active',
              'sex': 'male',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/ranch-supplies')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/livestock')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 'n1',
            'tag_id': 'Nueva',
            'species': enviado!['species'],
            'sex': enviado!['sex'],
            'mother_id': enviado!['mother_id'],
            'father_id': enviado!['father_id'],
            'status': 'active',
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: RanchoScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('+ Nuevo animal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('LINAJE / PADRES'), findsOneWidget);
    final formulario = find.byType(Form);
    Finder enFormulario(String texto) =>
        find.descendant(of: formulario, matching: find.text(texto));
    expect(enFormulario('Hembra'), findsOneWidget);
    expect(enFormulario('Macho'), findsOneWidget);
    expect(enFormulario('Sin definir'), findsOneWidget);

    // Madre: solo hembras o sin definir.
    await tester.tap(enFormulario('Madre'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Elegir madre'), findsOneWidget);
    final selectorMadre = find.byType(Dialog).last;
    expect(
      find.descendant(of: selectorMadre, matching: find.text('La Blanca')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: selectorMadre, matching: find.text('El Rey')),
      findsNothing,
    );
    await tester.tap(
      find.descendant(of: selectorMadre, matching: find.text('La Blanca')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('La Blanca · Pelibuey'), findsOneWidget);

    // Padre: solo machos o sin definir.
    await tester.tap(enFormulario('Padre / Semental'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Elegir padre / semental'), findsOneWidget);
    final selectorPadre = find.byType(Dialog).last;
    expect(
      find.descendant(of: selectorPadre, matching: find.text('El Rey')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: selectorPadre, matching: find.text('La Blanca')),
      findsNothing,
    );
    await tester.tap(
      find.descendant(of: selectorPadre, matching: find.text('El Rey')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(enFormulario('Hembra'));
    await tester.pump();
    await tester.ensureVisible(find.text('Guardar animal'));
    await tester.tap(find.text('Guardar animal'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['sex'], 'female');
    expect(enviado!['mother_id'], 'a1');
    expect(enviado!['father_id'], 'a2');
  });

  testWidgets('Rancho: al editar no se ofrece el propio animal como madre', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'livestock',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'a1',
              'tag_id': 'La Blanca',
              'species': 'Borrego',
              'status': 'active',
              'sex': 'female',
            },
            {
              'id': 'a2',
              'tag_id': 'El Rey',
              'species': 'Borrego',
              'status': 'active',
              'sex': 'male',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/ranch-supplies')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: RanchoScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('Editar').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(
      find.descendant(of: find.byType(Form), matching: find.text('Madre')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final selector = find.byType(Dialog).last;
    expect(
      find.descendant(of: selector, matching: find.text('La Blanca')),
      findsNothing,
    );
    expect(
      find.descendant(of: selector, matching: find.text('El Rey')),
      findsNothing,
    );
    expect(
      find.descendant(of: selector, matching: find.text('Sin especificar')),
      findsOneWidget,
    );
  });

  testWidgets('Rancho: registrar cría preselecciona a la madre', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'livestock',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'a1',
              'tag_id': 'La Blanca',
              'species': 'Vaca',
              'breed': 'Holstein',
              'status': 'active',
              'sex': 'female',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/ranch-supplies')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/livestock')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 'n1',
            'tag_id': 'Cría 1',
            'species': 'Vaca',
            'status': 'active',
            'sex': 'unknown',
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: RanchoScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('+ Registrar cría'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Especie y raza prellenadas desde la madre; madre ya elegida.
    expect(find.text('La Blanca · Holstein'), findsOneWidget);
    await tester.ensureVisible(find.text('Guardar animal'));
    await tester.tap(find.text('Guardar animal'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['species'], 'Vaca');
    expect(enviado!['mother_id'], 'a1');
    expect(enviado!['father_id'], isNull);
  });

  testWidgets('Rancho: la IA abre el formulario con madre/padre elegidos', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'livestock',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? enviado;
    final navigatorKey = GlobalKey<NavigatorState>();
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        return http.Response(
          jsonEncode([
            {
              'id': 'a1',
              'tag_id': 'La Blanca',
              'species': 'Borrego',
              'breed': 'Pelibuey',
              'status': 'active',
              'sex': 'female',
            },
            {
              'id': 'a2',
              'tag_id': 'El Rey',
              'species': 'Borrego',
              'breed': 'Dorper',
              'status': 'active',
              'sex': 'male',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/ranch-supplies')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/voice/parse-livestock')) {
        return http.Response(
          jsonEncode({
            'action': 'create_animal',
            'animal': {
              'tag_id': 'IA-1',
              'species': 'Borrego',
              'sex': 'female',
              'mother_name_or_tag': 'La Blanca',
              'father_name_or_tag': 'El Rey',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/livestock')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 'n1',
            'tag_id': 'IA-1',
            'species': 'Borrego',
            'sex': 'female',
            'status': 'active',
            'mother_id': enviado!['mother_id'],
            'father_id': enviado!['father_id'],
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            AssistantFloatingBubble(navigatorKey: navigatorKey),
          ],
        ),
        home: RanchoScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(
      find.byType(TextField).last,
      'registra una cría de La Blanca y El Rey',
    );
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // El formulario se abre con los padres detectados ya seleccionados.
    expect(find.text('Nuevo animal'), findsOneWidget);
    expect(find.text('La Blanca · Pelibuey'), findsOneWidget);
    expect(find.text('El Rey · Dorper'), findsOneWidget);

    await tester.ensureVisible(find.text('Guardar animal'));
    await tester.tap(find.text('Guardar animal'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['mother_id'], 'a1');
    expect(enviado!['father_id'], 'a2');
  });

  test('Acento 80/20 por módulo y actualización inmediata', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    expect(AppTheme.accentForMode('retail'), const Color(0xFFD6DEE5));
    expect(AppTheme.onAccentForMode('retail'), const Color(0xFF132E32));
    expect(AppTheme.accentForMode('food'), const Color(0xFFC88A5B));
    expect(AppTheme.onAccentForMode('food'), const Color(0xFF132E32));
    expect(AppTheme.accentForMode('livestock'), const Color(0xFF6B8E6E));
    expect(AppTheme.onAccentForMode('livestock'), const Color(0xFFFFFFFF));
    expect(AppTheme.accentForMode('hardware'), const Color(0xFFC5A059));
    expect(AppTheme.onAccentForMode('hardware'), const Color(0xFF132E32));
    // Modo desconocido cae en retail.
    expect(AppTheme.accentForMode('otro'), const Color(0xFFD6DEE5));

    // Cambiar de modo avisa al instante (sin recargar).
    final antes = ApiConfig.modeRevision.value;
    await ApiConfig.setBusinessMode('food');
    expect(ApiConfig.modeRevision.value, greaterThan(antes));
    expect(AppTheme.accentActual, const Color(0xFFC88A5B));

    await ApiConfig.setBusinessMode('livestock');
    expect(AppTheme.accentActual, const Color(0xFF6B8E6E));
    expect(AppTheme.onAccentActual, const Color(0xFFFFFFFF));

    await ApiConfig.setBusinessMode('retail');
    expect(AppTheme.accentActual, const Color(0xFFD6DEE5));
  });

  testWidgets('Registro: aviso de giro y envía business_mode elegido', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? enviado;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/auth/register')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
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
            'currency_code': 'MXN',
            'currency_symbol': r'$',
            'country_phone_code': '52',
            'timezone': 'America/Mexico_City',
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

    expect(
      find.text(
        'Elige el giro de tu negocio; podrás cambiarlo después solo con soporte.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Ferretería'));
    await tester.pump();
    await tester.tap(find.text('Ferretería'));
    await tester.pump();

    final campos = find.byType(TextFormField);
    expect(campos, findsNWidgets(4));
    await tester.enterText(campos.at(0), 'Mi Ferretería');
    await tester.enterText(campos.at(1), 'dueno');
    await tester.enterText(campos.at(2), 'secret1');
    await tester.enterText(campos.at(3), 'secret1');
    await tester.ensureVisible(find.text('Crear negocio y entrar'));
    await tester.pump();
    await tester.tap(find.text('Crear negocio y entrar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['business_mode'], 'hardware');
    expect(enviado!['nombre_tienda'], 'Mi Ferretería');
    expect(enviado!['username'], 'dueno');
  });

  testWidgets('Ferretería: anaqueles, filtro, asignación y caché', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Ferretería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'hardware',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final productos = <Map<String, dynamic>>[
      {
        'id': 'p1',
        'nombre': 'Codo PVC',
        'cantidad': 5,
        'precio_venta': 12.5,
        'categoria': 'Ferretería',
        'modulo': 'hardware',
        'shelf_id': 's1',
      },
      {
        'id': 'p2',
        'nombre': 'Martillo',
        'cantidad': 3,
        'precio_venta': 80,
        'categoria': 'Ferretería',
        'modulo': 'hardware',
      },
    ];
    Map<String, dynamic>? bodyPut;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        return http.Response(
          jsonEncode(productos),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/hardware-quotes')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/hardware-shelves')) {
        return http.Response(
          jsonEncode([
            {'id': 's1', 'nombre': 'Plomería'},
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PUT' && path.endsWith('/productos/p1')) {
        bodyPut = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({...productos[0], 'shelf_id': bodyPut!['shelf_id']}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HardwareScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Inventario'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Todos'), findsOneWidget);
    // Chip del filtro + badge del producto asignado.
    expect(find.text('Plomería'), findsNWidgets(2));
    expect(find.text('Gestionar anaqueles'), findsOneWidget);
    expect(find.text('Codo PVC'), findsOneWidget);
    expect(find.text('Martillo'), findsOneWidget);

    // Filtra por anaquel.
    await tester.tap(find.byKey(const ValueKey('anaquel-chip-s1')));
    await tester.pump();
    expect(find.text('Codo PVC'), findsOneWidget);
    expect(find.text('Martillo'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('anaquel-chip-todos')));
    await tester.pump();
    expect(find.text('Martillo'), findsOneWidget);

    // La lista de anaqueles queda en caché con la clave esperada.
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('cached_hardware_shelves_store1_hardware'),
      contains('Plomería'),
    );

    // Asigna "Sin asignar" al primer producto.
    await tester.tap(find.byTooltip('Asignar anaquel').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Asignar anaquel'), findsOneWidget);
    await tester.tap(find.text('Sin asignar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(bodyPut, isNotNull);
    expect(bodyPut!.containsKey('shelf_id'), isTrue);
    expect(bodyPut!['shelf_id'], isNull);
    // Sólo queda el chip del filtro, ya no el badge del producto.
    expect(find.text('Plomería'), findsOneWidget);
  });

  testWidgets('Ferretería: gestor crea, edita y borra anaqueles con conteo', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Ferretería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'hardware',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final shelves = <Map<String, dynamic>>[
      {
        'id': 's1',
        'name': 'Plomería',
        'code': 'A-1',
        'description': 'Codos y niples',
        'sort_order': 0,
        'product_count': 3,
      },
    ];
    Map<String, dynamic>? creadoBody;
    Map<String, dynamic>? editadoBody;
    String? borrado;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/hardware-quotes')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/hardware-shelves')) {
        return http.Response(
          jsonEncode(shelves),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/hardware-shelves')) {
        creadoBody = jsonDecode(request.body) as Map<String, dynamic>;
        final nuevo = {
          'id': 's2',
          'name': creadoBody!['nombre'],
          'code': creadoBody!['code'],
          'description': creadoBody!['description'],
          'sort_order': 1,
          'product_count': 0,
        };
        shelves.add(nuevo);
        return http.Response(
          jsonEncode(nuevo),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.endsWith('/hardware-shelves/s2')) {
        editadoBody = jsonDecode(request.body) as Map<String, dynamic>;
        final i = shelves.indexWhere((s) => s['id'] == 's2');
        shelves[i] = {
          ...shelves[i],
          'name': editadoBody!['nombre'],
          'code': editadoBody!['code'],
          'description': editadoBody!['description'],
        };
        return http.Response(
          jsonEncode(shelves[i]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'DELETE' && path.endsWith('/hardware-shelves/s1')) {
        borrado = 's1';
        shelves.removeWhere((s) => s['id'] == 's1');
        return http.Response(
          jsonEncode({'ok': true, 'mensaje': 'Anaquel eliminado', 'id': 's1'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HardwareScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Inventario'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('Gestionar anaqueles'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Anaqueles / Secciones'), findsOneWidget);
    expect(find.text('Plomería'), findsWidgets);
    expect(find.text('A-1'), findsOneWidget);
    expect(find.text('Codos y niples'), findsOneWidget);
    expect(find.text('3 producto(s)'), findsOneWidget);

    // Crear con nombre, código y descripción.
    await tester.tap(find.text('+ Nuevo anaquel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final campos = find.byType(TextFormField);
    expect(campos, findsNWidgets(3));
    await tester.enterText(campos.at(0), 'Tornillería');
    await tester.enterText(campos.at(1), 'B-2');
    await tester.enterText(campos.at(2), 'Tornillos finos');
    await tester.tap(find.text('Crear'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(creadoBody!['nombre'], 'Tornillería');
    expect(creadoBody!['code'], 'B-2');
    expect(creadoBody!['description'], 'Tornillos finos');
    expect(find.text('Tornillería'), findsOneWidget);
    expect(find.text('B-2'), findsOneWidget);
    expect(find.text('0 producto(s)'), findsOneWidget);

    // Editar el anaquel recién creado.
    await tester.tap(find.byTooltip('Editar anaquel').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Tornillería fina',
    );
    await tester.tap(find.text('Guardar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(editadoBody!['nombre'], 'Tornillería fina');
    expect(find.text('Tornillería fina'), findsOneWidget);

    // Borrar avisa del conteo y conserva los productos.
    await tester.tap(find.byTooltip('Borrar anaquel').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('3 producto(s) asignados'), findsOneWidget);
    expect(find.textContaining('NO se borrarán'), findsOneWidget);
    await tester.tap(find.text('Sí, borrar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(borrado, 's1');

    await tester.tap(find.text('Listo'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Plomería'), findsNothing);
  });

  testWidgets('Ferretería: producto nuevo con anaquel y alta rápida', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Ferretería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'hardware',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final shelves = <Map<String, dynamic>>[
      {
        'id': 's1',
        'name': 'Plomería',
        'code': 'A-1',
        'sort_order': 0,
        'product_count': 0,
      },
    ];
    Map<String, dynamic>? productoBody;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/hardware-quotes')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/hardware-shelves')) {
        return http.Response(
          jsonEncode(shelves),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/hardware-shelves')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final nuevo = {
          'id': 's3',
          'name': body['nombre'],
          'code': body['code'],
          'description': body['description'],
          'sort_order': 1,
          'product_count': 0,
        };
        shelves.add(nuevo);
        return http.Response(
          jsonEncode(nuevo),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/productos')) {
        productoBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'id': 'p1',
            'nombre': productoBody!['nombre'],
            'cantidad': productoBody!['cantidad'],
            'precio_venta': productoBody!['precio_venta'],
            'categoria': 'Ferretería',
            'shelf_id': productoBody!['shelf_id'],
            'location': productoBody!['location'],
            'modulo': 'hardware',
            'unit_type': productoBody!['unit_type'],
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HardwareScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Inventario'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('+ Nuevo producto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Nuevo producto'), findsOneWidget);

    // Alta rápida de anaquel desde el formulario del producto.
    await tester.tap(find.byTooltip('Nuevo anaquel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final camposAnaquel = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    expect(camposAnaquel, findsNWidgets(3));
    await tester.enterText(camposAnaquel.at(0), 'Pintura');
    await tester.enterText(camposAnaquel.at(1), 'C-3');
    await tester.tap(find.text('Crear'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Pintura · C-3'), findsOneWidget);

    // Elige el anaquel existente y llena los datos del producto.
    await tester.tap(find.byType(DropdownButton<String>).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Plomería · A-1').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final campos = find.byType(TextFormField);
    await tester.enterText(campos.at(0), 'Codo 1/2');
    // at(1) es el código de barras opcional (se deja vacío).
    await tester.enterText(campos.at(2), 'Genérica');
    await tester.enterText(campos.at(3), '1/2 pulgada');
    await tester.enterText(campos.at(4), 'Repisa 3');
    await tester.enterText(campos.at(5), '12.5');
    await tester.enterText(campos.at(6), '4');
    await tester.ensureVisible(find.text('Guardar producto'));
    await tester.tap(find.text('Guardar producto'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(productoBody, isNotNull);
    expect(productoBody!['nombre'], 'Codo 1/2');
    expect(productoBody!['shelf_id'], 's1');
    expect(productoBody!['location'], 'Repisa 3');
    expect(productoBody!['modulo'], 'hardware');
    expect(productoBody!['precio_venta'], 12.5);
    expect(productoBody!['cantidad'], 4);
  });

  testWidgets('Ferretería: Super Admin ve el selector de giro editable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Ferretería Sol',
      role: 'superadmin',
      employeeName: 'Soporte',
      businessMode: 'hardware',
      storeId: 'store2',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' &&
          (path.endsWith('/productos') ||
              path.endsWith('/hardware-quotes') ||
              path.endsWith('/hardware-shelves'))) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HardwareScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Tipo de negocio: Ferretería'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);

    await tester.tap(find.text('Tipo de negocio: Ferretería'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Modo de negocio'), findsOneWidget);
    expect(find.text('Modo Tienda (Abarrotes)'), findsOneWidget);
    expect(find.text('Modo Comida (Restaurante)'), findsOneWidget);
    expect(find.text('Modo Ganado / Rancho'), findsOneWidget);
    expect(find.text('Modo Ferretería'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Modo de negocio'), findsNothing);
  });

  test(
    'Vista previa: sólo superadmin, en memoria y sin tocar el modo real',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      addTearDown(ApiConfig.clearSession);

      await ApiConfig.saveSession(
        token: 't',
        tienda: 'Mi Tienda',
        role: 'owner',
        businessMode: 'retail',
        storeId: 's1',
      );
      ApiConfig.setPreviewBusinessMode('food');
      expect(ApiConfig.previewBusinessMode, isNull);
      expect(ApiConfig.effectiveBusinessMode, 'retail');

      await ApiConfig.saveSession(
        token: 't',
        tienda: 'Mi Tienda',
        role: 'superadmin',
        businessMode: 'retail',
        storeId: 's1',
      );
      ApiConfig.setPreviewBusinessMode('food');
      expect(ApiConfig.businessMode, 'retail');
      expect(ApiConfig.previewBusinessMode, 'food');
      expect(ApiConfig.effectiveBusinessMode, 'food');
      expect(AppTheme.accentActual, const Color(0xFFC88A5B));

      // Nunca se guarda en el almacenamiento local.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.contains('preview')), isEmpty);
      expect(prefs.getString('business_mode'), 'retail');

      // Una recarga (load) vuelve al giro real.
      await ApiConfig.load();
      expect(ApiConfig.previewBusinessMode, isNull);
      expect(ApiConfig.effectiveBusinessMode, 'retail');
      expect(ApiConfig.businessMode, 'retail');

      // Logout limpia cualquier vista previa activa.
      ApiConfig.setPreviewBusinessMode('hardware');
      expect(ApiConfig.previewBusinessMode, 'hardware');
      await ApiConfig.clearSession();
      expect(ApiConfig.previewBusinessMode, isNull);
    },
  );

  testWidgets('Panel Super Admin previsualiza un giro y vuelve al real', (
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
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response(
        '{}',
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: AdminScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Probar / Previsualizar Pantallas'), findsOneWidget);
    expect(find.text('Tienda'), findsOneWidget);
    expect(find.text('Comida'), findsOneWidget);
    expect(find.text('Ganado'), findsOneWidget);
    expect(find.text('Ferretería'), findsOneWidget);

    await tester.tap(find.text('Comida'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(ApiConfig.previewBusinessMode, 'food');
    expect(ApiConfig.businessMode, 'retail');
    expect(find.textContaining('Vista previa: Comida'), findsOneWidget);
    expect(find.text('Volver a mi negocio'), findsOneWidget);

    await tester.tap(find.text('Volver a mi negocio'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(ApiConfig.previewBusinessMode, isNull);
    expect(ApiConfig.businessMode, 'retail');
    expect(find.byType(DashboardScreen), findsOneWidget);
  });

  test('Vista previa: un 403 se explica como solo lectura', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 's1',
    );
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': 'Este módulo no está disponible.'}),
        403,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiService(client: client);
    addTearDown(api.dispose);

    ApiConfig.setPreviewBusinessMode('hardware');
    await expectLater(
      api.getAnimales(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'mensaje',
          contains('solo lectura para proteger los datos'),
        ),
      ),
    );

    ApiConfig.setPreviewBusinessMode(null);
    await expectLater(
      api.getAnimales(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'mensaje',
          'Este módulo no está disponible.',
        ),
      ),
    );
  });

  test('Suscripción: estado por sesión, vencido y limpieza', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);

    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
      freeItemLimit: 10,
      subscriptionRecordCount: 3,
    );
    expect(ApiConfig.esPreview, isTrue);
    expect(ApiConfig.esSoloLectura, isTrue);
    expect(ApiConfig.registrosRestantes, 7);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('subscription_status'), 'preview');

    await ApiConfig.actualizarSuscripcion({
      'subscription_status': 'active',
      'subscription_expires_at': '2030-01-01T00:00:00Z',
      'subscription_record_count': 12,
    });
    expect(ApiConfig.subscriptionStatus, 'active');
    expect(ApiConfig.subscriptionExpiresAt, isNotNull);
    expect(ApiConfig.subscriptionRecordCount, 12);

    await ApiConfig.actualizarSuscripcion({
      'subscription_expires_at': DateTime.now()
          .add(const Duration(days: 2))
          .toUtc()
          .toIso8601String(),
    });
    expect(ApiConfig.diasParaVencer, 2);
    expect(ApiConfig.porVencer, isTrue);
    await ApiConfig.actualizarSuscripcion({
      'subscription_expires_at': DateTime.now()
          .add(const Duration(days: 5))
          .toUtc()
          .toIso8601String(),
    });
    expect(ApiConfig.porVencer, isFalse);

    ApiConfig.marcarSuscripcionVencida();
    expect(ApiConfig.esSoloLectura, isTrue);

    await ApiConfig.clearSession();
    expect(ApiConfig.subscriptionStatus, 'lifetime');
    expect(ApiConfig.esSoloLectura, isFalse);
    expect(prefs.getString('subscription_status'), isNull);
  });

  testWidgets('Suscripción: el 402 de vista previa abre el modal y el plan', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
      freeItemLimit: 10,
      subscriptionRecordCount: 3,
    );
    addTearDown(ApiConfig.clearSession);

    final navigatorKey = GlobalKey<NavigatorState>();
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': 'subscription_required', 'status': 'preview'}),
        402,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiService(client: client);
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        home: SubscriptionGate(
          navigatorKey: navigatorKey,
          child: const Scaffold(body: Text('inicio')),
        ),
      ),
    );

    await expectLater(api.getAnimales(), throwsA(isA<ApiException>()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Activa tu cuenta de MaLife'), findsOneWidget);
    expect(find.text('Mensual'), findsOneWidget);
    expect(find.text('Trimestral'), findsOneWidget);
    expect(find.text('Anual'), findsOneWidget);
    expect(find.text('\$99 MXN'), findsOneWidget);
    expect(find.text('\$249 MXN'), findsOneWidget);
    expect(find.text('\$990 MXN'), findsOneWidget);
    expect(find.text('RECOMENDADO'), findsOneWidget);
    expect(find.text('Activar por WhatsApp'), findsOneWidget);
  });

  testWidgets('Suscripción: vencido muestra franja y modal de renovación', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'expired',
      freeItemLimit: 10,
      subscriptionRecordCount: 4,
    );
    addTearDown(ApiConfig.clearSession);

    final navigatorKey = GlobalKey<NavigatorState>();
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': 'subscription_expired'}),
        402,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiService(client: client);
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        home: SubscriptionGate(
          navigatorKey: navigatorKey,
          child: Scaffold(body: SubscriptionBanner(api: api)),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.text('Plan vencido · Solo lectura. Tus datos están seguros.'),
      findsOneWidget,
    );
    expect(find.text('Renovar'), findsOneWidget);

    await expectLater(api.getAnimales(), throwsA(isA<ApiException>()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Renueva tu plan'), findsOneWidget);
    expect(find.text('Activar por WhatsApp'), findsOneWidget);
    await tester.tap(find.byTooltip('Cerrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Renueva tu plan'), findsNothing);
  });

  testWidgets('Suscripción: franja de exploración abre los planes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
    );
    addTearDown(ApiConfig.clearSession);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: SubscriptionBanner()),
      ),
    );
    await tester.pump();
    expect(
      find.text(
        'Modo exploración · Activa tu plan para empezar a registrar y cobrar.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Ver planes'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Activa tu cuenta de MaLife'), findsOneWidget);
    expect(find.text('Activar por WhatsApp'), findsOneWidget);
  });

  testWidgets('Suscripción: alerta ámbar en los últimos 3 días', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DateTime enDias(int dias) {
      final ahora = DateTime.now();
      return DateTime(
        ahora.year,
        ahora.month,
        ahora.day,
        12,
      ).add(Duration(days: dias));
    }

    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'active',
      subscriptionExpiresAt: enDias(2),
    );
    addTearDown(ApiConfig.clearSession);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: SubscriptionBanner()),
      ),
    );
    await tester.pump();
    expect(
      find.text(
        'Tu plan vence en 2 días. Renueva ahora para no perder el acceso.',
      ),
      findsOneWidget,
    );
    expect(find.text('Renovar'), findsOneWidget);

    await ApiConfig.actualizarSuscripcion({
      'subscription_expires_at': enDias(1).toUtc().toIso8601String(),
    });
    await tester.pump();
    expect(
      find.text(
        'Tu plan vence mañana. Renueva para seguir operando sin '
        'interrupciones.',
      ),
      findsOneWidget,
    );

    await ApiConfig.actualizarSuscripcion({
      'subscription_expires_at': enDias(0).toUtc().toIso8601String(),
    });
    await tester.pump();
    expect(
      find.text('Tu plan vence hoy. Renueva para mantener tu cuenta activa.'),
      findsOneWidget,
    );

    await ApiConfig.actualizarSuscripcion({
      'subscription_expires_at': enDias(5).toUtc().toIso8601String(),
    });
    await tester.pump();
    expect(find.textContaining('Tu plan vence'), findsNothing);

    await ApiConfig.actualizarSuscripcion({
      'subscription_status': 'lifetime',
      'subscription_expires_at': null,
    });
    await tester.pump();
    expect(find.textContaining('Tu plan vence'), findsNothing);
  });

  testWidgets('SubscriptionModal: moneda por idioma y mensaje WhatsApp', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Mi Ferretería',
      role: 'owner',
      businessMode: 'hardware',
      storeId: 'store-9',
      subscriptionStatus: 'preview',
    );
    addTearDown(ApiConfig.clearSession);
    addTearDown(
      () => AppSettings.configure(
        language: 'es',
        currencyCode: 'MXN',
        currencySymbol: r'$',
      ),
    );
    await AppSettings.configure(
      language: 'en',
      currencyCode: 'USD',
      currencySymbol: r'$',
    );

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String? mensaje;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => SubscriptionModal.show(
                context,
                onWhatsApp: (m) => mensaje = m,
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('\$3 USD'), findsOneWidget);
    expect(find.text('\$7 USD'), findsOneWidget);
    expect(find.text('\$25 USD'), findsOneWidget);
    expect(find.text('Monthly'), findsOneWidget);
    expect(find.text('Quarterly'), findsOneWidget);
    expect(find.text('Annual'), findsOneWidget);

    await tester.tap(find.text('Annual'));
    await tester.pump();
    await tester.tap(find.text('Activar por WhatsApp'));
    await tester.pump();
    expect(mensaje, isNotNull);
    expect(mensaje, contains('Annual'));
    expect(mensaje, contains('Mi Ferretería'));
    expect(mensaje, contains('Hardware'));
    expect(mensaje, contains('store-9'));
  });

  testWidgets('Panel admin: pestaña Suscripciones activa planes', (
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

    final suscripciones = <Map<String, dynamic>>[
      {
        'id': 's1',
        'store_id': 's1',
        'name': 'Rancho A',
        'business_mode': 'livestock',
        'subscription_status': 'preview',
        'subscription_expires_at': null,
        'free_item_limit': 10,
        'record_count': 4,
        'last_payment_at': null,
        'last_payment_notes': null,
      },
      {
        'id': '6b2c28bbb94167db29b258f8',
        'store_id': '6b2c28bbb94167db29b258f8',
        'name': 'Ferretería B',
        'business_mode': 'hardware',
        'subscription_status': 'expired',
        'subscription_expires_at': null,
        'free_item_limit': 10,
        'record_count': 7,
        'last_payment_at': '2026-11-01T10:00:00Z',
        'last_payment_notes': 'Transferencia',
      },
      {
        'id': 's3',
        'store_id': 's3',
        'name': 'Taller C',
        'business_mode': 'retail',
        'subscription_status': 'active',
        'subscription_expires_at': DateTime.now()
            .add(const Duration(days: 2))
            .toUtc()
            .toIso8601String(),
        'days_remaining': 2,
        'free_item_limit': 10,
        'record_count': 2,
        'last_payment_at': null,
        'last_payment_notes': null,
      },
    ];
    Map<String, dynamic>? activado;
    final diasEnviados = <Object>[];
    String? accion;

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
          jsonEncode(suscripciones),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' &&
          path.endsWith('/admin/stores/s1/activate-plan')) {
        activado = jsonDecode(request.body) as Map<String, dynamic>;
        diasEnviados.add(activado!['days']!);
        accion = 'activar';
        suscripciones[0] = {
          ...suscripciones[0],
          'subscription_status': activado!['days'] == 'lifetime'
              ? 'lifetime'
              : 'active',
          'subscription_expires_at': activado!['days'] == 'lifetime'
              ? null
              : '2030-01-01T00:00:00Z',
          'last_payment_at': '2026-12-23T12:00:00Z',
          'last_payment_notes': activado!['notes'],
        };
        return http.Response(
          jsonEncode(suscripciones[0]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' &&
          path.endsWith('/admin/stores/s1/expire-plan')) {
        accion = 'expirar';
        suscripciones[0] = {
          ...suscripciones[0],
          'subscription_status': 'expired',
        };
        return http.Response(
          jsonEncode(suscripciones[0]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: AdminScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('Suscripciones'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Rancho A'), findsOneWidget);
    expect(find.text('Ferretería B'), findsOneWidget);
    expect(find.text('Ganado'), findsWidgets);
    expect(find.text('Exploración'), findsOneWidget);
    expect(find.text('Vencido'), findsOneWidget);
    expect(find.text('4/10 registros'), findsOneWidget);
    expect(find.byTooltip('Copiar ID'), findsWidgets);
    expect(find.textContaining('6b2c28bb'), findsOneWidget);
    expect(find.textContaining('Último pago:'), findsOneWidget);
    expect(find.textContaining('Transferencia'), findsOneWidget);

    // Buscador por nombre y por store_id.
    final buscador = find.byType(TextFormField).first;
    await tester.enterText(buscador, '6b2c28bb');
    await tester.pump();
    expect(find.text('Ferretería B'), findsOneWidget);
    expect(find.text('Rancho A'), findsNothing);
    await tester.enterText(buscador, 'Taller C');
    await tester.pump();
    expect(find.text('Por vencer (2d)'), findsOneWidget);
    await tester.enterText(buscador, 'Rancho A');
    await tester.pump();
    // Texto del buscador + tarjeta del negocio.
    expect(find.text('Rancho A'), findsNWidgets(2));
    expect(find.text('Ferretería B'), findsNothing);

    await tester.tap(find.text('+ 30 días'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(accion, 'activar');
    expect(find.textContaining('Activo hasta'), findsOneWidget);

    await tester.tap(find.text('+ 90 días'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('+ 1 año'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(diasEnviados, [30, 90, 365]);

    await tester.tap(find.text('Vitalicio'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(diasEnviados.last, 'lifetime');
    expect(find.text('Vitalicio'), findsWidgets);
    // Una cuenta vitalicia nunca muestra la acción de suspender ni vence.
    expect(find.text('Suspender'), findsNothing);
    expect(find.text('Vencido'), findsNothing);
    expect(accion, 'activar');
  });

  testWidgets('Escáner de nota: margen recalcula en vivo y guarda', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Abarrotes',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var parseos = 0;
    Map<String, dynamic>? aplicado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/invoices/parse-photo')) {
        parseos++;
        return http.Response(
          jsonEncode({
            'supplier': 'Distribuidora',
            'multiplier': 1.22,
            'round_sale_price': false,
            'items': [
              {
                'name': 'Coca-Cola 600',
                'quantity': 12,
                'unit_cost': 10,
                'suggested_price': null,
                'sale_price': 12.2,
                'matched_product_id': 'p1',
                'matched_product_name': 'Coca-Cola 600',
                'action': 'update',
              },
              {
                'name': 'Galletas Marías',
                'quantity': 8,
                'unit_cost': 5,
                'suggested_price': null,
                'sale_price': 6.1,
                'matched_product_id': null,
                'matched_product_name': null,
                'action': 'create',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/invoices/apply')) {
        aplicado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'saved_count': 2,
            'created_count': 1,
            'updated_count': 1,
            'invoice_id': 'inv1',
            'message': 'Listo: 2 registros guardados.',
          }),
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
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push(InvoiceScannerScreen.route(api: api)),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.enterText(
      find.byKey(const ValueKey('nota-texto')),
      'Coca 12 x 10, galletas 8 x 5',
    );
    await tester.tap(find.byTooltip('Leer texto'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(parseos, 1);
    expect(find.text('Nota de proveedor · 2 productos'), findsOneWidget);
    expect(find.text('Actualiza stock'), findsOneWidget);
    expect(find.text('Nuevo'), findsOneWidget);
    expect(find.text('Costo 10.00'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('nota-precio-0')))
          .controller!
          .text,
      '12.20',
    );

    // Cambiar el margen recalcula localmente, sin otra llamada al servidor.
    await tester.enterText(
      find.byKey(const ValueKey('nota-multiplicador')),
      '1.30',
    );
    await tester.pump();
    expect(parseos, 1);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('nota-precio-0')))
          .controller!
          .text,
      '13.00',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('nota-precio-1')))
          .controller!
          .text,
      '6.50',
    );

    await tester.enterText(
      find.byKey(const ValueKey('nota-precio-0')),
      '13.50',
    );
    await tester.tap(find.byKey(const ValueKey('nota-guardar')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(aplicado, isNotNull);
    final items = (aplicado!['items'] as List).cast<Map<String, dynamic>>();
    expect(items, hasLength(2));
    expect(items[0]['sale_price'], 13.5);
    expect(items[0]['matched_product_id'], 'p1');
    expect(find.text('Listo: 2 registros guardados.'), findsOneWidget);
  });

  testWidgets('Margen de precios se edita y guarda', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'X',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'lifetime',
    );
    addTearDown(ApiConfig.clearSession);

    Map<String, dynamic>? guardado;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/stores/settings')) {
        return http.Response(
          jsonEncode({
            'default_price_multiplier': 1.22,
            'round_sale_price': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.endsWith('/stores/settings')) {
        guardado = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'default_price_multiplier': 1.35,
            'round_sale_price': true,
          }),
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
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => PricingSettingsDialog.show(context, api: api),
              child: const Text('abrir margen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir margen'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Margen de precios'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '1.35');
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.text('Guardar margen'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(guardado, isNotNull);
    expect(guardado!['default_price_multiplier'], 1.35);
    expect(guardado!['round_sale_price'], isTrue);
  });

  testWidgets('Panel admin: Suscripciones sólo para super_admin', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Tienda normal',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: AdminScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Tiendas'), findsWidgets);
    expect(find.text('Suscripciones'), findsNothing);
  });

  testWidgets('Proveedores: agenda, llegada, falta y alta', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Ferretería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'hardware',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final hoy = DateTime.now();
    DateTime enDias(int dias, {int hora = 10}) {
      final d = DateTime.now().add(Duration(days: dias));
      return DateTime(d.year, d.month, d.day, hora);
    }

    String iso(DateTime d) => d.toUtc().toIso8601String();
    String corta(DateTime d) {
      final local = d.toLocal();
      String dos(int v) => v.toString().padLeft(2, '0');
      return '${dos(local.day)}/${dos(local.month)}/${local.year}';
    }

    final lista = <Map<String, dynamic>>[
      {
        'id': 's1',
        'name': 'Coca-Cola',
        'phone': '555-1234',
        'products_note': 'Refrescos',
        'next_visit_date': iso(DateTime(hoy.year, hoy.month, hoy.day, 10)),
        'recurrence': 'weekly',
        'last_status': 'pending',
        'missed_count': 0,
      },
      {
        'id': 's3',
        'name': 'Panadería',
        'next_visit_date': iso(enDias(5)),
        'recurrence': 'monthly',
        'last_status': 'pending',
        'missed_count': 0,
      },
      {
        'id': 's2',
        'name': 'Distribuidora',
        'next_visit_date': iso(enDias(-1)),
        'recurrence': 'once',
        'last_status': 'missed',
        'missed_count': 2,
      },
    ];
    Map<String, dynamic>? estadoBody;
    Map<String, dynamic>? creadoBody;
    String? estadoPath;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/suppliers')) {
        return http.Response(
          jsonEncode(lista),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && path.endsWith('/suppliers')) {
        creadoBody = jsonDecode(request.body) as Map<String, dynamic>;
        final nuevo = {
          'id': 's4',
          'name': creadoBody!['name'],
          'phone': creadoBody!['phone'],
          'products_note': creadoBody!['products_note'],
          'next_visit_date': creadoBody!['next_visit_date'],
          'recurrence': creadoBody!['recurrence'],
          'last_status': 'pending',
          'missed_count': 0,
        };
        lista.add(nuevo);
        return http.Response(
          jsonEncode(nuevo),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      final match = RegExp(r'/suppliers/([^/]+)/status').firstMatch(path);
      if (request.method == 'PATCH' && match != null) {
        estadoPath = match.group(1);
        estadoBody = jsonDecode(request.body) as Map<String, dynamic>;
        final i = lista.indexWhere((p) => p['id'] == estadoPath);
        lista[i] = {
          ...lista[i],
          'last_status': estadoBody!['status'],
          'missed_count':
              (lista[i]['missed_count'] as int? ?? 0) +
              (estadoBody!['status'] == 'missed' ? 1 : 0),
          if (estadoBody!['next_visit_date'] != null)
            'next_visit_date': estadoBody!['next_visit_date'],
        };
        return http.Response(
          jsonEncode(lista[i]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ProveedoresScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Ordenados por próxima visita: atrasado, hoy, futuro.
    expect(find.text('Distribuidora'), findsOneWidget);
    expect(find.text('Atrasado / No llegó'), findsOneWidget);
    expect(find.text('2 faltas'), findsOneWidget);
    expect(find.text('Llega hoy'), findsOneWidget);
    expect(find.text('Próximo: ${corta(enDias(5))}'), findsOneWidget);
    expect(find.text('Coca-Cola'), findsOneWidget);

    // Llegó en el primero (atrasado).
    await tester.tap(find.text('Llegó').first);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(estadoPath, 's2');
    expect(estadoBody!['status'], 'arrived');

    // No llegó en el siguiente.
    await tester.tap(find.text('No llegó').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('No llegó ·'), findsOneWidget);
    await tester.tap(find.text('Registrar y reprogramar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(estadoBody!['status'], 'missed');
    expect(estadoBody!['next_visit_date'], isNotNull);

    // Alta corta con recurrencia.
    await tester.tap(find.text('+ Nuevo proveedor'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final campos = find.byType(TextFormField);
    await tester.enterText(campos.at(0), 'Nuevo Prov');
    await tester.enterText(campos.at(1), '777-0000');
    await tester.enterText(campos.at(2), 'Agua');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Semanal'),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Guardar'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(creadoBody, isNotNull);
    expect(creadoBody!['name'], 'Nuevo Prov');
    expect(creadoBody!['phone'], '777-0000');
    expect(creadoBody!['products_note'], 'Agua');
    expect(creadoBody!['recurrence'], 'weekly');
    expect(find.text('Nuevo Prov'), findsOneWidget);
  });

  test(
    'Empleados visible en retail/food/hardware y oculto en livestock',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      addTearDown(ApiConfig.clearSession);
      await ApiConfig.saveSession(
        token: 't',
        tienda: 'X',
        role: 'owner',
        businessMode: 'retail',
        storeId: 's1',
      );
      expect(ApiConfig.empleadosDisponibles, isTrue);
      expect(ApiConfig.proveedoresDisponibles, isTrue);
      await ApiConfig.setBusinessMode('food');
      expect(ApiConfig.empleadosDisponibles, isTrue);
      expect(ApiConfig.proveedoresDisponibles, isTrue);
      await ApiConfig.setBusinessMode('hardware');
      expect(ApiConfig.empleadosDisponibles, isTrue);
      expect(ApiConfig.proveedoresDisponibles, isTrue);
      await ApiConfig.setBusinessMode('livestock');
      expect(ApiConfig.empleadosDisponibles, isFalse);
      expect(ApiConfig.proveedoresDisponibles, isFalse);

      // La vista previa manda sobre el modo real.
      await ApiConfig.saveSession(
        token: 't',
        tienda: 'X',
        role: 'superadmin',
        businessMode: 'retail',
        storeId: 's1',
      );
      ApiConfig.setPreviewBusinessMode('livestock');
      expect(ApiConfig.empleadosDisponibles, isFalse);
      expect(ApiConfig.proveedoresDisponibles, isFalse);
      ApiConfig.setPreviewBusinessMode(null);
      expect(ApiConfig.empleadosDisponibles, isTrue);
      expect(ApiConfig.proveedoresDisponibles, isTrue);
    },
  );

  testWidgets('Ferretería muestra Empleados y Ganado lo oculta', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Ferretería Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'hardware',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' &&
          (path.endsWith('/productos') ||
              path.endsWith('/hardware-quotes') ||
              path.endsWith('/hardware-shelves'))) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: HardwareScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Botón directo visible en el encabezado, sin abrir Ajustes.
    expect(find.byKey(const ValueKey('proveedores-directo')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Empleados'), findsOneWidget);
    expect(find.text('Proveedores'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // En Ganado la entrada desaparece por completo.
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Rancho Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'livestock',
      storeId: 'store1',
    );
    final ranchoClient = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' &&
          (path.endsWith('/livestock') || path.endsWith('/ranch-supplies'))) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: RanchoScreen(api: ApiService(client: ranchoClient)),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Empleados'), findsNothing);
    expect(find.text('Proveedores'), findsNothing);
    expect(find.byIcon(Icons.local_shipping_outlined), findsNothing);
    expect(find.byKey(const ValueKey('proveedores-directo')), findsNothing);
  });

  testWidgets('Tienda: botón directo de Proveedores en el encabezado', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Tienda Sol',
      role: 'owner',
      employeeName: 'Dueño',
      businessMode: 'retail',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/categories')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && path.endsWith('/suppliers')) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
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

    // Visible sin abrir Ajustes.
    expect(find.byKey(const ValueKey('proveedores-directo')), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('proveedores-directo')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('proveedores-directo')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // La ruta crea su propio ApiService (sin mock): basta comprobar que
    // navegó a la agenda (el botón de alta siempre se dibuja).
    expect(find.text('+ Nuevo proveedor'), findsOneWidget);
    expect(find.text('Agenda de llegadas y seguimiento'), findsOneWidget);
  });

  testWidgets('Burbuja expandida: fuera o X la encogen al borde', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Tienda Sol',
      role: 'owner',
      businessMode: 'retail',
      storeId: 'store1',
    );
    addTearDown(ApiConfig.clearSession);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final navigatorKey = GlobalKey<NavigatorState>();
    final client = MockClient((request) async => http.Response('{}', 404));
    final api = ApiService(client: client);
    AssistantBridge.instance.registrar(
      'circulo',
      AssistantContexto(
        cuenta: Cuenta(),
        catalogo: () => const [],
        api: api,
        refrescar: () {},
      ),
    );
    addTearDown(() => AssistantBridge.instance.desregistrar('circulo'));

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        theme: AppTheme.dark(),
        builder: (context, child) => Stack(
          children: [
            child ?? const SizedBox.shrink(),
            AssistantFloatingBubble(navigatorKey: navigatorKey),
          ],
        ),
        home: const Scaffold(body: Text('inicio')),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester
          .getSize(find.byKey(const ValueKey('assistant-circle-expandido')))
          .width,
      closeTo(390 * 0.68, 1),
    );
    expect(find.byKey(const ValueKey('assistant-face-idle')), findsOneWidget);

    // Tocar fuera del círculo (fondo oscurecido) lo encoge de vuelta.
    await tester.tapAt(const Offset(8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('assistant-circle-expandido')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('assistant-bubble-face')), findsOneWidget);

    // Reabrir y cerrar con la X.
    await tester.tap(find.byKey(const ValueKey('assistant-bubble-face')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('assistant-circle-expandido')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('assistant-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey('assistant-circle-expandido')),
      findsNothing,
    );
  });

  testWidgets('ActionPreviewCard muestra create_category', (tester) async {
    final accion = AgentAction.fromJson({
      'type': 'create_category',
      'summary': '',
      'payload': {'name': 'Bebidas'},
    });
    expect(accion.name, 'Bebidas');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: ActionPreviewCard(
            actions: [accion],
            onGuardar: (_) {},
            onCancelar: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Crear categoría: Bebidas'), findsOneWidget);
    expect(find.byIcon(Icons.category_rounded), findsOneWidget);
  });
}
