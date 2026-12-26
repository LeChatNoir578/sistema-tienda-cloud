import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/services/category_service.dart';

ApiService _apiConCategorias(List<Map<String, dynamic>> categorias) {
  return ApiService(
    client: MockClient((request) async {
      if (request.method == 'GET' && request.url.path.endsWith('/categories')) {
        return http.Response(
          jsonEncode(categorias),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    }),
  );
}

void main() {
  test('perfil nuevo arranca sin categorías y limpia cachés previas', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'categorias_cache_v1': jsonEncode(['Bimbo', 'General / Otros']),
      'categorias_cache_v2_tienda-vieja': jsonEncode(['Bebidas']),
      'productos_cache_tienda-vieja': jsonEncode(['Producto viejo']),
      'cached_products_store-vieja_retail': jsonEncode(['Producto viejo']),
    });
    addTearDown(ApiConfig.clearSession);

    await ApiConfig.saveSession(
      token: 't-nueva',
      tienda: 'Tienda Nueva',
      role: 'owner',
      businessMode: 'retail',
      storeId: 'tienda-nueva',
    );

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith(CategoryService.prefijoCache)),
      isEmpty,
    );
    expect(prefs.getString('categorias_cache_v1'), isNull);
    expect(prefs.containsKey('productos_cache_tienda-vieja'), isFalse);
    expect(prefs.containsKey('cached_products_store-vieja_retail'), isFalse);

    final api = _apiConCategorias(const []);
    addTearDown(api.dispose);
    await CategoryService.instance.ensureLoaded(api);

    expect(CategoryService.instance.categorias.value, isEmpty);
    expect(CategoryService.instance.detalles.value, isEmpty);
    // La respuesta vacía del backend se aplica y se persiste como vacía.
    expect(prefs.getString('categorias_cache_v2_tienda-nueva'), '[]');
  });

  test(
    'respuesta vacía del backend reemplaza caché local de la tienda',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      addTearDown(ApiConfig.clearSession);

      await ApiConfig.saveSession(
        token: 't',
        tienda: 'Tienda A',
        role: 'owner',
        businessMode: 'retail',
        storeId: 'tienda-a',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'categorias_cache_v2_tienda-a',
        jsonEncode(['Categoría vieja']),
      );

      final api = _apiConCategorias(const []);
      addTearDown(api.dispose);
      await CategoryService.instance.ensureLoaded(api);

      expect(CategoryService.instance.categorias.value, isEmpty);
      expect(CategoryService.instance.detalles.value, isEmpty);
      expect(prefs.getString('categorias_cache_v2_tienda-a'), '[]');
    },
  );

  test(
    'categorías creadas se aíslan por tienda y se limpian al salir',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      addTearDown(ApiConfig.clearSession);

      await ApiConfig.saveSession(
        token: 't-a',
        tienda: 'Tienda A',
        role: 'owner',
        businessMode: 'retail',
        storeId: 'tienda-a',
      );
      final api = _apiConCategorias(const [
        {'id': 'c1', 'nombre': 'Bebidas', 'base': false},
      ]);
      addTearDown(api.dispose);
      await CategoryService.instance.ensureLoaded(api);

      expect(CategoryService.instance.categorias.value, ['Bebidas']);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('categorias_cache_v2_tienda-a'),
        contains('Bebidas'),
      );

      await ApiConfig.clearSession();

      expect(CategoryService.instance.categorias.value, isEmpty);
      expect(CategoryService.instance.detalles.value, isEmpty);
      expect(
        prefs.getKeys().where(
          (k) => k.startsWith(CategoryService.prefijoCache),
        ),
        isEmpty,
      );

      // Otra tienda en el mismo dispositivo no hereda las categorías de A.
      await ApiConfig.saveSession(
        token: 't-b',
        tienda: 'Tienda B',
        role: 'owner',
        businessMode: 'retail',
        storeId: 'tienda-b',
      );
      final apiB = _apiConCategorias(const []);
      addTearDown(apiB.dispose);
      await CategoryService.instance.ensureLoaded(apiB);
      expect(CategoryService.instance.categorias.value, isEmpty);
    },
  );

  test('cambio de giro limpia categorías en memoria y en disco', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);

    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Tienda A',
      role: 'owner',
      businessMode: 'retail',
      storeId: 'tienda-a',
    );
    final api = _apiConCategorias(const [
      {'id': 'c1', 'nombre': 'Abarrotes', 'base': false},
    ]);
    addTearDown(api.dispose);
    await CategoryService.instance.ensureLoaded(api);
    expect(CategoryService.instance.categorias.value, ['Abarrotes']);

    await ApiConfig.setBusinessMode('food');

    expect(CategoryService.instance.categorias.value, isEmpty);
    expect(CategoryService.instance.detalles.value, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith(CategoryService.prefijoCache)),
      isEmpty,
    );
  });

  test('cambio de vista previa del superadmin limpia categorías', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    addTearDown(ApiConfig.clearSession);

    await ApiConfig.saveSession(
      token: 't-admin',
      tienda: 'Admin',
      role: 'superadmin',
      businessMode: 'retail',
      storeId: 'tienda-admin',
    );
    final api = _apiConCategorias(const [
      {'id': 'c1', 'nombre': 'Abarrotes', 'base': false},
    ]);
    addTearDown(api.dispose);
    await CategoryService.instance.ensureLoaded(api);
    expect(CategoryService.instance.categorias.value, ['Abarrotes']);

    await ApiConfig.setPreviewBusinessMode('hardware');
    expect(ApiConfig.previewBusinessMode, 'hardware');
    expect(CategoryService.instance.categorias.value, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith(CategoryService.prefijoCache)),
      isEmpty,
    );

    final api2 = _apiConCategorias(const [
      {'id': 'c2', 'nombre': 'Herramientas', 'base': false},
    ]);
    addTearDown(api2.dispose);
    await CategoryService.instance.ensureLoaded(api2);
    expect(CategoryService.instance.categorias.value, ['Herramientas']);

    await ApiConfig.setPreviewBusinessMode(null);
    expect(CategoryService.instance.categorias.value, isEmpty);
    expect(
      prefs.getKeys().where((k) => k.startsWith(CategoryService.prefijoCache)),
      isEmpty,
    );
  });

  test(
    'respuesta tardía de la tienda anterior se descarta tras logout',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      addTearDown(ApiConfig.clearSession);

      await ApiConfig.saveSession(
        token: 't-vieja',
        tienda: 'Tienda Vieja',
        role: 'owner',
        businessMode: 'retail',
        storeId: 'tienda-vieja',
      );

      final respuesta = Completer<http.Response>();
      final empezo = Completer<void>();
      final api = ApiService(
        client: MockClient((request) async {
          if (!empezo.isCompleted) empezo.complete();
          return respuesta.future;
        }),
      );
      addTearDown(api.dispose);

      final carga = CategoryService.instance.ensureLoaded(api);
      await empezo.future;

      await ApiConfig.clearSession();
      respuesta.complete(
        http.Response(
          jsonEncode([
            {'id': 'c1', 'nombre': 'Fuga', 'base': false},
          ]),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      await carga;

      expect(CategoryService.instance.categorias.value, isEmpty);
      expect(CategoryService.instance.detalles.value, isEmpty);
    },
  );
}
