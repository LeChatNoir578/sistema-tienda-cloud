import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/api_config.dart';
import 'package:sistema_tienda_cloud/models/ganado.dart';
import 'package:sistema_tienda_cloud/screens/rancho_screen.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/arbol_ganado.dart';

void main() {
  test('Ganado: siguiente paso se formatea y la fecha no se desfasa', () {
    final animal = Animal.fromJson({
      'id': 'a1',
      'tag_id': 'La Blanca',
      'species': 'Borrego',
      'next_step': 'Destete',
      'next_step_note': '',
      'next_step_date': '2027-02-15T00:00:00',
    });

    expect(animal.nextStep, 'Destete');
    expect(animal.nextStepNote, isNull);
    expect(animal.nextStepDate, DateTime(2027, 2, 15));
    expect(animal.textoSiguientePaso, 'Siguiente paso: Destete — 15/02');
    expect(
      formatearSiguientePaso(
        paso: 'Vacunación',
        fecha: DateTime(2027, 3, 2),
        nota: 'Refuerzo anual',
      ),
      'Siguiente paso: Vacunación — 02/03 · Refuerzo anual',
    );
    expect(formatearSiguientePaso(), 'Sin siguiente paso');
    expect(formatoFechaApi(DateTime(2027, 2, 5)), '2027-02-05');
    expect(etiquetaSexoGanado('female'), 'Hembra');
    expect(etiquetaSexoGanado('male'), 'Macho');
    expect(etiquetaSexoGanado('unknown'), 'Sin definir');
  });

  test('Ganado: árbol de descendencia se parsea de forma recursiva', () {
    final arbol = ArbolAnimal.fromJson({
      'id': 'a1',
      'tag_id': 'La Blanca',
      'species': 'Borrego',
      'breed': 'Pelibuey',
      'sex': 'female',
      'offspring_count': 1,
      'next_step': 'Destete',
      'next_step_date': '2027-02-15',
      'children': [
        {
          'id': 'c1',
          'tag_id': 'C-1',
          'species': 'Borrego',
          'sex': 'male',
          'next_step': 'Vacunación',
          'next_step_date': '2027-03-02',
          'children': [
            {
              'id': 'g1',
              'tag_id': 'N-1',
              'species': 'Borrego',
              'sex': 'female',
            },
          ],
        },
      ],
    });

    expect(arbol.nombreCorto, 'La Blanca');
    expect(arbol.tieneDescendencia, isTrue);
    expect(arbol.textoSiguientePaso, 'Siguiente paso: Destete — 15/02');
    expect(arbol.hijos.single.tagId, 'C-1');
    expect(
      arbol.hijos.single.textoSiguientePaso,
      'Siguiente paso: Vacunación — 02/03',
    );
    expect(arbol.hijos.single.hijos.single.tagId, 'N-1');
  });

  testWidgets('ArbolGanado: nodos, ramas, zoom y acciones rápidas', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final raiz = ArbolAnimal(
      id: 'a1',
      tagId: 'La Blanca',
      especie: 'Borrego',
      raza: 'Pelibuey',
      sexo: 'female',
      nacimiento: DateTime(2023, 1, 1),
      nextStep: 'Destete',
      nextStepDate: DateTime(2027, 2, 15),
      hijos: [
        ArbolAnimal(
          id: 'c1',
          tagId: 'C-1',
          especie: 'Borrego',
          raza: 'Dorper',
          sexo: 'male',
          nextStep: 'Vacunación',
          nextStepDate: DateTime(2027, 3, 2),
        ),
        const ArbolAnimal(
          id: 'c2',
          tagId: 'C-2',
          especie: 'Borrego',
          sexo: 'female',
        ),
      ],
    );

    final abiertos = <String>[];
    final crias = <String>[];
    final pasos = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ArbolGanado(
              raiz: raiz,
              onAbrirFicha: (nodo) => abiertos.add(nodo.id),
              onAgregarCria: (nodo) => crias.add(nodo.id),
              onEditarSiguientePaso: (nodo) => pasos.add(nodo.id),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(find.text('RAÍZ'), findsOneWidget);
    expect(find.text('La Blanca'), findsOneWidget);
    expect(find.text('Hembra'), findsNWidgets(2));
    expect(find.text('Macho'), findsOneWidget);
    expect(find.text('Siguiente paso: Destete — 15/02'), findsOneWidget);
    expect(find.text('Siguiente paso: Vacunación — 02/03'), findsOneWidget);
    expect(find.text('Agregar siguiente paso'), findsOneWidget);

    await tester.tap(find.text('Siguiente paso: Destete — 15/02'));
    await tester.pump();
    expect(pasos, ['a1']);
    expect(abiertos, isEmpty);

    await tester.tap(find.byTooltip('Agregar cría a La Blanca'));
    await tester.pump();
    expect(crias, ['a1']);

    await tester.tap(find.byTooltip('Abrir ficha de La Blanca'));
    await tester.pump();
    expect(abiertos, ['a1']);
  });

  testWidgets('Rancho: árbol genealógico y edición de siguiente paso', (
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

    final raiz = <String, dynamic>{
      'id': 'a1',
      'tag_id': 'La Blanca',
      'species': 'Borrego',
      'breed': 'Pelibuey',
      'sex': 'female',
      'status': 'active',
      'weight_kg': 45.5,
      'birth_date': '2023-01-01T00:00:00Z',
      'offspring_count': 1,
      'next_step': 'Destete',
      'next_step_note': null,
      'next_step_date': '2027-02-15T00:00:00',
    };
    final cria = <String, dynamic>{
      'id': 'c1',
      'tag_id': 'C-1',
      'species': 'Borrego',
      'breed': 'Pelibuey',
      'sex': 'male',
      'status': 'active',
      'weight_kg': 12,
      'birth_date': '2025-01-01T00:00:00Z',
      'offspring_count': 0,
    };
    Map<String, dynamic>? enviado;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path.endsWith('/livestock')) {
        return http.Response(
          jsonEncode([raiz]),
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
      if (request.method == 'GET' &&
          path.endsWith('/livestock/a1/tree')) {
        return http.Response(
          jsonEncode({
            'root': {
              ...raiz,
              'children': [cria],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' &&
          path.endsWith('/livestock/a1/lineage')) {
        return http.Response(
          jsonEncode({
            'animal': raiz,
            'mother': null,
            'father': null,
            'offspring': [cria],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'PATCH' && path.endsWith('/livestock/a1')) {
        enviado = jsonDecode(request.body) as Map<String, dynamic>;
        raiz['next_step'] = enviado!['next_step'];
        raiz['next_step_note'] = enviado!['next_step_note'];
        raiz['next_step_date'] = enviado!['next_step_date'] == null
            ? null
            : '${enviado!['next_step_date']}T00:00:00';
        return http.Response(
          jsonEncode(raiz),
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
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('ÁRBOL GENEALÓGICO'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('Siguiente paso: Destete — 15/02'), findsOneWidget);
    expect(find.text('C-1'), findsOneWidget);

    await tester.tap(find.text('Siguiente paso: Destete — 15/02'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Siguiente paso'), findsOneWidget);
    expect(find.text('TIPO DE ACCIÓN'), findsOneWidget);

    await tester.tap(find.text('Vacunación'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Refuerzo anual');
    await tester.ensureVisible(find.text('Guardar'));
    await tester.tap(find.text('Guardar'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['next_step'], 'Vacunación');
    expect(enviado!['next_step_note'], 'Refuerzo anual');
    expect(enviado!['next_step_date'], '2027-02-15');
    expect(
      find.text('Siguiente paso: Vacunación — 15/02 · Refuerzo anual'),
      findsOneWidget,
    );
  });

  testWidgets('Rancho: selector de foto Cámara/Galería y siguiente paso', (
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
            'tag_id': 'Nueva',
            'species': 'Borrego',
            'status': 'active',
            'sex': enviado!['sex'],
            'next_step': enviado!['next_step'],
            'next_step_note': enviado!['next_step_note'],
            'next_step_date': enviado!['next_step_date'],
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

    expect(find.text('Tomar / subir foto'), findsOneWidget);
    await tester.tap(find.text('Tomar / subir foto'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Elegir foto'), findsOneWidget);
    expect(find.text('Tomar foto'), findsOneWidget);
    expect(find.text('Elegir de galería'), findsOneWidget);

    await tester.tap(find.text('Cancelar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Elegir foto'), findsNothing);

    await tester.ensureVisible(find.text('Destete'));
    await tester.tap(find.text('Destete'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField).last,
      'A las crías',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Guardar animal'));
    await tester.tap(find.text('Guardar animal'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(enviado, isNotNull);
    expect(enviado!['next_step'], 'Destete');
    expect(enviado!['next_step_note'], 'A las crías');
    expect(enviado!['next_step_date'], isNull);
  });
}
