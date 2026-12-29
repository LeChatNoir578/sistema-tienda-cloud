import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/dialogs/checkout_dialog.dart';
import 'package:sistema_tienda_cloud/models/cuenta.dart';
import 'package:sistema_tienda_cloud/models/producto.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/services/productos_cache.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/animal_foto.dart';
import 'package:sistema_tienda_cloud/widgets/country_ambient_animation.dart';
import 'package:sistema_tienda_cloud/widgets/glass_container.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    ProductosCache.limpiarMemoria();
    await ApiConfig.clearSession();
  });

  testWidgets(
    'GlassContainer nunca crea BackdropFilter aunque el tema pida blur',
    (tester) async {
      final theme = ScreenTheme.fromJson({
        'glassmorphism_calibration': {
          'glass_tint_color': '#1C3D42',
          'glass_opacity_start': 0.95,
          'glass_opacity_end': 0.92,
          'blur_sigma_x': 24.0,
          'blur_sigma_y': 24.0,
          'border_color': '#99526A6F',
        },
      }, fallback: ScreenTheme.dashboardFallback);

      await tester.pumpWidget(
        MaterialApp(
          home: GlassThemeScope(
            theme: theme,
            child: Scaffold(
              body: GlassContainer(blur: 24, child: const Text('Tarjeta')),
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsNothing);
      final container = tester.widget<Container>(
        find.ancestor(
          of: find.text('Tarjeta'),
          matching: find.byType(Container),
        ),
      );
      final decoration = container.decoration! as BoxDecoration;
      expect((decoration.border! as Border).top.width, 1.0);
      final gradient = decoration.gradient! as LinearGradient;
      expect(gradient.colors.first.a, inInclusiveRange(0.80, 0.96));
    },
  );

  testWidgets(
    'CountryAmbientAnimation aísla su pintura y se pausa al pedirlo',
    (tester) async {
      final key = GlobalKey<CountryAmbientAnimationState>();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 80,
              child: CountryAmbientAnimation(country: 'MX'),
            ),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(CountryAmbientAnimation),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 80,
              child: CountryAmbientAnimation(key: key, country: 'MX'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(key.currentState!.isAnimating, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 80,
              child: CountryAmbientAnimation(
                key: key,
                country: 'MX',
                activa: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(key.currentState!.isAnimating, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'CountryAmbientAnimation se detiene mientras hay un cobro encima',
    (tester) async {
      final key = GlobalKey<CountryAmbientAnimationState>();
      final navigator = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 80,
              child: CountryAmbientAnimation(key: key, country: 'SV'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(key.currentState!.isAnimating, isTrue);

      navigator.currentState!.push<void>(
        DialogRoute<void>(
          context: navigator.currentContext!,
          builder: (_) => const AlertDialog(title: Text('Cobrando')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(key.currentState!.isAnimating, isFalse);

      navigator.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(key.currentState!.isAnimating, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'ProductosCache persiste, aísla por perfil y se limpia al cerrar sesión',
    () async {
      final producto = Producto.fromJson({
        'id': 'p1',
        'nombre': 'Refresco',
        'cantidad': 9,
        'precio_venta': 18.5,
      });
      await ProductosCache.guardar(
        storeId: 's1',
        businessMode: 'retail',
        modulo: 'retail',
        productos: [producto],
      );

      final leido = await ProductosCache.leer(
        storeId: 's1',
        businessMode: 'retail',
        modulo: 'retail',
      );
      expect(leido!.single.nombre, 'Refresco');
      expect(leido.single.precioVenta, 18.5);
      expect(
        await ProductosCache.leer(
          storeId: 's2',
          businessMode: 'retail',
          modulo: 'retail',
        ),
        isNull,
      );
      expect(
        await ProductosCache.leer(
          storeId: 's1',
          businessMode: 'hardware',
          modulo: 'hardware',
        ),
        isNull,
      );

      await ApiConfig.clearSession();
      expect(
        await ProductosCache.leer(
          storeId: 's1',
          businessMode: 'retail',
          modulo: 'retail',
        ),
        isNull,
      );
    },
  );

  testWidgets('Dashboard abre y busca desde la caché sin llamar a la API', (
    tester,
  ) async {
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 'store-cache',
    );
    addTearDown(ApiConfig.clearSession);

    await ProductosCache.guardar(
      storeId: 'store-cache',
      businessMode: 'retail',
      modulo: 'retail',
      productos: [
        Producto.fromJson({
          'id': 'p1',
          'nombre': 'Coca-Cola 600',
          'barcode': '7501055300011',
          'cantidad': 12,
          'precio_venta': 18.5,
        }),
        Producto.fromJson({
          'id': 'p2',
          'nombre': 'Galletas Marías',
          'cantidad': 5,
          'precio_venta': 14,
        }),
      ],
    );

    var peticiones = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/productos')) {
        peticiones += 1;
      }
      return http.Response('{}', 503);
    });

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: DashboardScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Coca-Cola 600'), findsOneWidget);
    expect(find.text('Galletas Marías'), findsOneWidget);
    expect(peticiones, 0, reason: 'El catálogo cacheado evita el viaje de red');

    final buscador = find.byType(TextFormField).first;
    await tester.ensureVisible(buscador);
    await tester.enterText(buscador, 'coca');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Coca-Cola 600'), findsOneWidget);
    expect(find.text('Galletas Marías'), findsNothing);
    expect(peticiones, 0, reason: 'Buscar en caché no consulta FastAPI');
  });

  testWidgets('Dashboard ajusta stock de forma optimista y revierte si falla', (
    tester,
  ) async {
    await ApiConfig.saveSession(
      token: 'test-token',
      tienda: 'Mi Tienda',
      role: 'owner',
      businessMode: 'retail',
      storeId: 'store-opt',
    );
    addTearDown(ApiConfig.clearSession);

    final producto = {
      'id': 'p1',
      'nombre': 'Leche 1 L',
      'cantidad': 5,
      'precio_venta': 22,
      'categoria': 'Lácteos',
    };
    final falloPendiente = Completer<http.Response>();
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/productos')) {
        return http.Response(
          jsonEncode([producto]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.endsWith('/productos/p1/ajustar')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (!falloPendiente.isCompleted) {
          return falloPendiente.future;
        }
        return http.Response(
          jsonEncode({
            ...producto,
            'cantidad': (producto['cantidad'] as int) + (body['delta'] as int),
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: DashboardScreen(api: ApiService(client: client)),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Sin esperar a la red: el toque '+1' actualiza el stock en el mismo frame.
    final mas = find.byTooltip('Agregar 1 unidad').first;
    await tester.ensureVisible(mas);
    await tester.tap(mas);
    await tester.pump();
    expect(find.text('Stock 6'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Stock 6'), findsWidgets);

    // Si FastAPI tarda o falla, el usuario ya ve el nuevo stock y la UI sigue
    // respondiendo; al fallar se revierte en memoria.
    await tester.tap(find.byTooltip('Agregar 1 unidad').first);
    await tester.pump();
    expect(find.text('Stock 7'), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    falloPendiente.complete(http.Response('{"detail":"sin conexión"}', 503));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Stock 6'), findsWidgets);
  });

  testWidgets(
    'Checkout: código cacheado se agrega al carrito sin consultar API',
    (tester) async {
      await ApiConfig.saveSession(
        token: 'test-token',
        tienda: 'Mi Tienda',
        role: 'owner',
        businessMode: 'retail',
        storeId: 'store-checkout',
      );
      addTearDown(ApiConfig.clearSession);

      final cuenta = Cuenta();
      final producto = Producto.fromJson({
        'id': 'p1',
        'nombre': 'Refresco Lunar',
        'barcode': '7501055300011',
        'cantidad': 9,
        'precio_venta': 18.5,
        'categoria': 'Bebidas',
      });
      var peticiones = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/productos')) {
          peticiones += 1;
        }
        return http.Response('{}', 404);
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: CheckoutDialog(
              api: ApiService(client: client),
              theme: ScreenTheme.dashboardFallback,
              cuenta: cuenta,
              catalogo: [producto],
              modulo: 'retail',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final campo = find.byType(TextField).last;
      await tester.ensureVisible(campo);
      await tester.enterText(campo, '7501055300011');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(cuenta.unidades, 1);
      expect(cuenta.total, 18.5);
      expect(find.textContaining('Refresco Lunar agregado'), findsOneWidget);
      expect(
        peticiones,
        0,
        reason: 'Escaneo desde catálogo local es instantáneo',
      );
    },
  );

  testWidgets('AnimalFoto limita la resolución de decodificación en RAM', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetDevicePixelRatio);

    const pngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
        'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AnimalFoto(
            foto: 'data:image/png;base64,$pngBase64',
            tamano: 40,
          ),
        ),
      ),
    );
    final provider = tester.widget<Image>(find.byType(Image)).image;
    expect(provider, isA<ResizeImage>());
    final resize = provider as ResizeImage;
    expect(resize.width, 80); // 40 * dpr(3) limitado a 2x
    expect(resize.height, 80);
  });
}
