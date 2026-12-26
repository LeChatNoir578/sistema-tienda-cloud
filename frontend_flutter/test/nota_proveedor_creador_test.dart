import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/models/nota_proveedor.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/invoice_scanner_screen.dart';
import 'package:sistema_tienda_cloud/screens/supplier_note_creator_screen.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/utils/formatters.dart';
import 'package:sistema_tienda_cloud/utils/nota_malife.dart';
import 'package:sistema_tienda_cloud/widgets/glass_container.dart';
import 'package:sistema_tienda_cloud/utils/nota_proveedor_export.dart';

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: GlassThemeScope(theme: ScreenTheme.dashboardFallback, child: child),
    ),
  );
  await tester.pump();
}

String _textoDe(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

/// Extrae el texto de un PDF: descifra el stream FlateDecode y reconstruye
/// las palabras de los operadores `TJ`/`Tj`.
String _textoPdf(List<int> bytes) {
  final texto = latin1.decode(bytes, allowInvalid: true);
  final m = RegExp(r'stream\r?\n').firstMatch(texto);
  if (m == null) return '';
  final inicio = m.end;
  final fin = texto.indexOf('endstream', inicio);
  if (fin < 0) return '';
  final chunk = texto.substring(inicio, fin).trim();
  final stream = List<int>.generate(chunk.length, (i) => chunk.codeUnitAt(i));
  final contenido = String.fromCharCodes(ZLibCodec().decode(stream));
  final palabras = <String>[];
  for (final match in RegExp(r'\[([^\]]*)\]').allMatches(contenido)) {
    for (final palabra in match.group(1)!.split(RegExp(r'\s+'))) {
      final limpio = palabra.replaceAll('(', '').replaceAll(')', '');
      if (limpio.isNotEmpty) palabras.add(limpio);
    }
  }
  return palabras.join(' ');
}

/// Texto del campo "Nombre del proveedor" (clave `creador-proveedor`).
String _proveedorDe(WidgetTester tester) {
  final w = tester.widget<GlassTextField>(
    find.byKey(const ValueKey('creador-proveedor')),
  );
  return w.controller!.text;
}

void main() {
  test(
    'Nota MaLife: esquema, subtotales, total, archivo y PDF en memoria',
    () async {
      final ahora = DateTime(2026, 12, 23, 12, 30);
      final nota = construirNotaProveedorJson(
        supplier: '  Dental Supply ',
        customer: 'Tienda Central',
        generatedAt: ahora,
        items: const [
          NotaCreadorItem(
            name: 'Colgate 900g',
            quantity: 2,
            unitCost: 23,
            suggestedPrice: 34,
          ),
          NotaCreadorItem(name: 'Coca 600', quantity: 10, unitCost: 13),
          NotaCreadorItem(name: '   ', quantity: 3, unitCost: 99),
        ],
      );

      expect(nota['schema'], 'malife_nota_proveedor_v1');
      expect((nota['fecha'] as String).endsWith('Z'), isTrue);
      expect(nota['proveedor'], 'Dental Supply');
      expect(nota['cliente'], 'Tienda Central');
      final productos = (nota['productos'] as List).cast<Map<String, dynamic>>();
      expect(productos, hasLength(2));
      expect(productos[0]['nombre'], 'Colgate 900g');
      expect(productos[0]['cantidad'], 2);
      expect(productos[0]['precio_compra'], 23);
      expect(productos[0]['precio_venta'], 34.0);
      expect(productos[0]['codigo_barras'], isNull);
      expect(productos[0]['categoria'], 'General / Otros');
      expect(productos[0]['subtotal'], 46.0);
      expect(productos[1]['precio_venta'], isNull);
      expect(productos[1]['subtotal'], 130.0);
      expect(nota['total'], 176.0);

      expect(nombreArchivoNotaProveedor(ahora), 'Nota_20261223.malife.json');
      expect(nombreArchivoNotaProveedor(ahora, pdf: true), 'Nota_20261223.pdf');
      // El nombre del proveedor se limpia (espacios y especiales) en el
      // nombre del archivo: Nota_DistribuidoraLópez_20261223.pdf
      expect(
        nombreArchivoNotaProveedor(
          ahora,
          pdf: true,
          proveedor: 'Distribuidora López',
        ),
        'Nota_DistribuidoraLópez_20261223.pdf',
      );

      // El JSON codificado se puede volver a leer y conserva los renglones.
      final contenido = codificarNotaProveedor(nota);
      final archivo = leerNotaMalife(contenido);
      expect(archivo.supplier, 'Dental Supply');
      expect(archivo.customer, 'Tienda Central');
      expect(archivo.fecha, isNotNull);
      expect(archivo.items, hasLength(2));
      expect(archivo.items[0]['nombre'], 'Colgate 900g');
      expect(archivo.items[0]['cantidad'], 2);
      expect(archivo.items[0]['precio_compra'], 23);
      expect(archivo.items[0]['precio_venta'], 34);
      expect(archivo.items[0]['categoria'], 'General / Otros');
      expect(archivo.items[1]['codigo_barras'], isNull);

      // PDF en memoria, con título, datos del proveedor, tabla, total y
      // pie de página.
      final bytes = await generarPdfNotaProveedor(nota);
      expect(bytes.length, greaterThan(800));
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      final pdfCompleto = latin1.decode(bytes, allowInvalid: true);
      expect(pdfCompleto, contains('%%EOF'));
      final pdfTexto = _textoPdf(bytes);
      expect(notaProveedorPdfFooter, contains('Hecho con MaLife'));
      expect(pdfTexto, contains('Nota de Pedido / Entrega'));
      expect(pdfTexto, contains('Nombre del Proveedor: Dental Supply'));
      expect(pdfTexto, contains('Fecha: 2026-12-23'));
      expect(pdfTexto, contains('Folio: NP-20261223-001'));
      expect(pdfTexto, contains('Cliente / tienda: Tienda Central'));
      expect(pdfTexto, contains('Cantidad'));
      expect(pdfTexto, contains('Producto'));
      expect(pdfTexto, contains('Precio Unitario'));
      expect(pdfTexto, contains('Precio Sugerido'));
      expect(pdfTexto, contains('Subtotal'));
      expect(pdfTexto, contains('Total general'));
      expect(pdfTexto, contains('Total general: \$176.00'));
      expect(pdfTexto, contains(notaProveedorPdfFooter));
    },
  );

  test('leerNotaMalife acepta el esquema nativo y el anterior', () {
    final nativo = leerNotaMalife(
      jsonEncode({
        'schema': 'malife_nota_proveedor_v1',
        'proveedor': 'Distribuidora',
        'fecha': '2026-12-23T12:30:00.000Z',
        'productos': [
          {
            'nombre': 'Coca 600',
            'cantidad': 12,
            'precio_compra': 10,
            'precio_venta': 15,
            'codigo_barras': '7501234567890',
            'categoria': 'Coca-Cola',
          },
        ],
        'total': 120,
      }),
    );
    expect(nativo.supplier, 'Distribuidora');
    expect(nativo.items.single['nombre'], 'Coca 600');
    expect(nativo.items.single['precio_venta'], 15);
    expect(nativo.items.single['codigo_barras'], '7501234567890');
    expect(nativo.items.single['categoria'], 'Coca-Cola');

    final legacy = leerNotaMalife(
      jsonEncode({
        'schema': 'malife_supplier_note_v1',
        'supplier': 'Distribuidora',
        'items': [
          {'name': 'Galletas', 'quantity': 2, 'unit_cost': 5},
        ],
        'total': 10,
      }),
    );
    expect(legacy.items.single['nombre'], 'Galletas');
    expect(legacy.items.single['precio_compra'], 5);
  });

  test('leerNotaMalife rechaza archivos inválidos con mensajes claros', () {
    expect(
      () => leerNotaMalife('no es json'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'El archivo no contiene un JSON válido.',
        ),
      ),
    );
    expect(
      () => leerNotaMalife(jsonEncode({'schema': 'otro', 'items': []})),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'El archivo no es una nota MaLife válida.',
        ),
      ),
    );
    expect(
      () => leerNotaMalife(
        jsonEncode({
          'schema': 'malife_supplier_note_v1',
          'items': [
            {'name': '   '},
          ],
        }),
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'La nota MaLife no trae productos.',
        ),
      ),
    );
  });

  testWidgets(
    'Creador de notas: precarga el proveedor de la sesión y botones PDF/JSON',
    (tester) async {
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

      final client = MockClient((request) async => http.Response('{}', 404));
      final api = ApiService(client: client);
      addTearDown(api.dispose);

      await _pump(tester, SupplierNoteCreatorScreen(api: api));

      // El campo "Nombre del proveedor" se precarga con la tienda de la
      // sesión (fuente local del usuario logueado).
      expect(_proveedorDe(tester), 'Abarrotes');
      expect(find.text('Descargar Nota (PDF)'), findsOneWidget);
      expect(
        find.text('Exportar para importar en MaLife (.json)'),
        findsOneWidget,
      );
      expect(
        find.text('Descargar / Compartir archivo MaLife (.json)'),
        findsNothing,
      );

      // El proveedor editable: el usuario puede ajustarlo.
      await tester.enterText(
        find.byKey(const ValueKey('creador-proveedor')),
        'Distribuidora López',
      );
      await tester.pump();
      expect(_proveedorDe(tester), 'Distribuidora López');

      // Una fila de producto para validar la exportación.
      await tester.enterText(
        find.byKey(const ValueKey('creador-nombre-0')),
        'Coca 600',
      );
      await tester.enterText(
        find.byKey(const ValueKey('creador-cantidad-0')),
        '2',
      );
      await tester.enterText(
        find.byKey(const ValueKey('creador-costo-0')),
        '10',
      );
      await tester.enterText(
        find.byKey(const ValueKey('creador-sugerido-0')),
        '12',
      );
      await tester.pump();
      expect(find.text('Total: ${formatMoney(20)}'), findsOneWidget);

      // Botón secundario: exportar para importar en MaLife (.json).
      await tester.ensureVisible(
        find.text('Exportar para importar en MaLife (.json)'),
      );
      await tester.pump();
      await tester.tap(find.text('Exportar para importar en MaLife (.json)'));
      await tester.pump();
      expect(
        find.text('Archivo MaLife generado. Compártelo por WhatsApp.'),
        findsOneWidget,
      );

      // Botón principal: Descargar Nota (PDF).
      await tester.ensureVisible(find.text('Descargar Nota (PDF)'));
      await tester.pump();
      await tester.tap(find.text('Descargar Nota (PDF)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Nota en PDF generada.'), findsOneWidget);
    },
  );

  testWidgets('Creador de notas: gratis desde el inicio en vista previa', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'has_seen_onboarding': true,
    });
    await ApiConfig.saveSession(
      token: 't',
      tienda: 'Tienda Nueva',
      role: 'owner',
      businessMode: 'retail',
      storeId: 's1',
      subscriptionStatus: 'preview',
    );
    addTearDown(ApiConfig.clearSession);
    expect(ApiConfig.esSoloLectura, isTrue);

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var interpretes = 0;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' &&
          (path.endsWith('/productos') || path.endsWith('/categories'))) {
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' &&
          path.endsWith('/supplier-notes/parse-voice')) {
        interpretes++;
        return http.Response(
          jsonEncode({
            'supplier_name': 'Proveedor Nuevo',
            'items': [
              {
                'name': 'Producto Demo',
                'quantity': 3,
                'unit_cost': 10,
                'suggested_price': 15,
                'subtotal': 30,
              },
            ],
            'total': 30,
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
        home: GlassThemeScope(
          theme: ScreenTheme.dashboardFallback,
          child: DashboardScreen(api: api),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final acceso = find.text('Generar Nota de Proveedor (gratis)');
    expect(acceso, findsOneWidget);
    await tester.ensureVisible(acceso);
    await tester.pump();
    await tester.tap(acceso, warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('creador-texto')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('creador-texto')),
      'tres productos demo a 10',
    );
    await tester.tap(find.text('Interpretar con IA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(interpretes, 1);
    expect(_textoDe(tester, 'creador-nombre-0'), 'Producto Demo');
    expect(find.text('Total: ${formatMoney(30)}'), findsOneWidget);
  });

  testWidgets('Creador de notas: interpreta, edita, agrega y quita renglones', (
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

    var llamadas = 0;
    Map<String, dynamic>? cuerpo;
    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/supplier-notes/parse-voice')) {
        llamadas++;
        cuerpo = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'supplier_name': 'Dental Supply',
            'items': [
              {
                'name': 'Colgate 900g',
                'quantity': 2,
                'unit_cost': 23,
                'suggested_price': 34,
                'subtotal': 46,
              },
              {
                'name': 'Coca 600',
                'quantity': 10,
                'unit_cost': 13,
                'suggested_price': null,
                'subtotal': 130,
              },
            ],
            'total': 176,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 404);
    });
    final api = ApiService(client: client);
    addTearDown(api.dispose);

    await _pump(tester, SupplierNoteCreatorScreen(api: api));
    expect(find.text('Generar Nota de Proveedor'), findsOneWidget);
    expect(find.byKey(const ValueKey('creador-nombre-0')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('creador-texto')),
      'dos colgate de 900 a 23, diez cocas de 600 a 13',
    );
    await tester.tap(find.text('Interpretar con IA'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(llamadas, 1);
    expect(cuerpo?['text'], contains('colgate'));
    expect(cuerpo?['lang'], 'es');
    expect(_textoDe(tester, 'creador-nombre-0'), 'Colgate 900g');
    expect(_textoDe(tester, 'creador-cantidad-0'), '2');
    expect(_textoDe(tester, 'creador-costo-0'), '23.00');
    expect(_textoDe(tester, 'creador-sugerido-0'), '34.00');
    expect(_textoDe(tester, 'creador-nombre-1'), 'Coca 600');
    // El campo "Nombre del proveedor" se precarga con la tienda de la sesión.
    expect(_proveedorDe(tester), 'Abarrotes');
    expect(find.text('2 productos'), findsOneWidget);
    expect(find.text('Total: ${formatMoney(176)}'), findsOneWidget);

    // Editar cantidad recalcula subtotal y total en vivo.
    await tester.enterText(
      find.byKey(const ValueKey('creador-cantidad-0')),
      '3',
    );
    await tester.pump();
    expect(find.text('2 productos'), findsOneWidget);
    expect(find.text('Total: ${formatMoney(176 + 23)}'), findsOneWidget);

    // Alta manual de un renglón.
    await tester.ensureVisible(find.text('+ Agregar'));
    await tester.tap(find.text('+ Agregar'));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('creador-nombre-2')),
      'Jabón',
    );
    await tester.enterText(
      find.byKey(const ValueKey('creador-cantidad-2')),
      '4',
    );
    await tester.enterText(
      find.byKey(const ValueKey('creador-costo-2')),
      '5.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('creador-sugerido-2')),
      '8',
    );
    await tester.pump();
    expect(find.text('3 productos'), findsOneWidget);
    expect(find.text('Total: ${formatMoney(199 + 22)}'), findsOneWidget);

    // Exportar JSON funciona sin escribir en el inventario.
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump();
    await tester.ensureVisible(
      find.text('Exportar para importar en MaLife (.json)'),
    );
    await tester.pump();
    await tester.tap(find.text('Exportar para importar en MaLife (.json)'));
    await tester.pump();
    expect(
      find.text('Archivo MaLife generado. Compártelo por WhatsApp.'),
      findsOneWidget,
    );

    // Quitar un renglón actualiza la lista y el total.
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('creador-quitar-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('creador-quitar-0')));
    await tester.pump();
    expect(find.byKey(const ValueKey('creador-nombre-2')), findsNothing);
    expect(_textoDe(tester, 'creador-nombre-0'), 'Coca 600');
    expect(_textoDe(tester, 'creador-nombre-1'), 'Jabón');
    expect(find.text('2 productos'), findsOneWidget);
    expect(find.text('Total: ${formatMoney(130 + 22)}'), findsOneWidget);
    expect(llamadas, 1);
  });

  testWidgets(
    'Importar .malife.json: preview ×1.22 editable y POST /invoices/apply',
    (tester) async {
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

      // 1) El proveedor dicta su lista y el creador la exporta como .malife.json.
      final nota = construirNotaProveedorJson(
        supplier: 'Distribuidora',
        items: const [
          NotaCreadorItem(
            name: 'Coca-Cola 600',
            quantity: 12,
            unitCost: 10,
            suggestedPrice: 15,
          ),
          NotaCreadorItem(name: 'Galletas Marías', quantity: 8, unitCost: 5),
        ],
      );
      final archivoJson = codificarNotaProveedor(nota);
      final archivo = leerNotaMalife(archivoJson);

      // 2) El importador envía los renglones al backend (sin Groq) y éste
      //    devuelve el preview con el multiplicador de la tienda.
      Map<String, dynamic>? aplicado;
      String? importadoBody;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'POST' &&
            path.endsWith('/invoices/parse-photo')) {
          importadoBody = utf8.decode(request.bodyBytes, allowMalformed: true);
          return http.Response(
            jsonEncode({
              'supplier': archivo.supplier,
              'multiplier': 1.22,
              'round_sale_price': false,
              'items': [
                {
                  'name': 'Coca-Cola 600',
                  'quantity': 12,
                  'unit_cost': 10,
                  'suggested_price': 15,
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

      final preview = await api.parseInvoicePhoto(
        itemsJson: jsonEncode(archivo.items),
        supplier: archivo.supplier,
      );
      expect(importadoBody, contains('items_json'));
      expect(importadoBody, contains('Coca-Cola 600'));
      expect(importadoBody, contains('Distribuidora'));
      expect(preview.multiplicador, 1.22);
      expect(preview.items.first.accion, 'update');
      expect(preview.items.first.precioVenta, 12.2);
      expect(preview.items.last.accion, 'create');

      // 3) El preview muestra los campos y aplica ×1.22 en vivo.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(InvoiceScannerScreen.route(api: api, inicial: preview)),
                child: const Text('abrir importador'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir importador'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Nota de proveedor · 2 productos'), findsOneWidget);
      expect(find.text('Actualiza stock'), findsOneWidget);
      expect(find.text('Nuevo'), findsOneWidget);
      expect(find.text('Costo 10.00'), findsOneWidget);
      expect(find.text('Venta ×1.22'), findsNWidgets(2));
      expect(_textoDe(tester, 'nota-precio-0'), '12.20');
      expect(_textoDe(tester, 'nota-precio-1'), '6.10');
      expect(_textoDe(tester, 'nota-cantidad-0'), '12');
      expect(find.text('Distribuidora'), findsOneWidget);

      // Multiplicador editable: recalcula sin volver a llamar al servidor.
      await tester.enterText(
        find.byKey(const ValueKey('nota-multiplicador')),
        '1.30',
      );
      await tester.pump();
      expect(find.text('Venta ×1.30'), findsNWidgets(2));
      expect(_textoDe(tester, 'nota-precio-0'), '13.00');
      expect(_textoDe(tester, 'nota-precio-1'), '6.50');

      // Ajuste manual de precio y cantidad, luego guardar/actualizar todos.
      await tester.enterText(
        find.byKey(const ValueKey('nota-precio-0')),
        '13.50',
      );
      await tester.enterText(
        find.byKey(const ValueKey('nota-cantidad-0')),
        '14',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('nota-guardar')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(aplicado, isNotNull);
      expect(aplicado!['supplier'], 'Distribuidora');
      final items = (aplicado!['items'] as List).cast<Map<String, dynamic>>();
      expect(items, hasLength(2));
      expect(items[0]['name'], 'Coca-Cola 600');
      expect(items[0]['matched_product_id'], 'p1');
      expect(items[0]['quantity'], 14.0);
      expect(items[0]['sale_price'], 13.5);
      expect(items[1]['name'], 'Galletas Marías');
      expect(items[1]['matched_product_id'], isNull);
      expect(items[1]['sale_price'], 6.5);
      expect(find.text('Listo: 2 registros guardados.'), findsOneWidget);
    },
  );

  testWidgets(
    'Importar nota nativa: precio_venta editable, desmarcar y aplicar seleccionados',
    (tester) async {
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

      Map<String, dynamic>? aplicado;
      final client = MockClient((request) async {
        if (request.method == 'POST' &&
            request.url.path.endsWith('/invoices/apply')) {
          aplicado = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'saved_count': 1,
              'created_count': 0,
              'updated_count': 1,
              'invoice_id': 'inv1',
              'message': 'Listo: 1 registros guardados.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });
      final api = ApiService(client: client);
      addTearDown(api.dispose);

      const preview = NotaProveedorParse(
        proveedor: 'Distribuidora',
        items: [
          NotaProveedorItem(
            nombre: 'Coca-Cola 600',
            cantidad: 12,
            costo: 10,
            precioVenta: 15,
            codigoBarras: '7501234567890',
            categoria: 'Coca-Cola',
            productoId: 'p1',
            productoNombre: 'Coca-Cola 600',
            accion: 'update',
          ),
          NotaProveedorItem(
            nombre: 'Galletas Marías',
            cantidad: 8,
            costo: 5,
            precioVenta: 6.5,
            categoria: 'Galletas Gamesa',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(InvoiceScannerScreen.route(api: api, inicial: preview)),
                child: const Text('abrir importador'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir importador'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Respeta el precio_venta de la nota nativa y muestra categoría/código.
      expect(_textoDe(tester, 'nota-precio-0'), '15.00');
      expect(_textoDe(tester, 'nota-precio-1'), '6.50');
      expect(find.text('Coca-Cola'), findsOneWidget);
      expect(find.text('7501234567890'), findsOneWidget);

      // Desmarcar un producto lo excluye del guardado.
      await tester.tap(find.byKey(const ValueKey('nota-incluir-1')));
      await tester.pump();
      expect(find.text('Guardar / Actualizar todos (1)'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('nota-precio-0')),
        '16',
      );
      await tester.tap(find.byKey(const ValueKey('nota-guardar')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(aplicado, isNotNull);
      final items = (aplicado!['items'] as List).cast<Map<String, dynamic>>();
      expect(items, hasLength(1));
      expect(items.single['name'], 'Coca-Cola 600');
      expect(items.single['quantity'], 12.0);
      expect(items.single['sale_price'], 16.0);
      expect(items.single['barcode'], '7501234567890');
      expect(items.single['category'], 'Coca-Cola');
    },
  );
}
