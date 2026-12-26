import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/dialogs/manual_amount_pad.dart';
import 'package:sistema_tienda_cloud/models/cuenta.dart';
import 'package:sistema_tienda_cloud/services/api_service.dart';
import 'package:sistema_tienda_cloud/services/assistant_bridge.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/assistant_floating_bubble.dart';

Future<void> _pumpPad(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: GlassThemeScope(theme: ScreenTheme.dashboardFallback, child: child),
    ),
  );
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
}

Future<void> _escribir(WidgetTester tester, String digitos) async {
  for (final d in digitos.split('')) {
    await _tapKey(tester, 'manual-key-$d');
  }
}

Future<void> _operacion(WidgetTester tester, String op) async {
  await _tapKey(tester, 'manual-op-$op');
}

Future<void> _agregar(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Agregar a la cuenta'));
  await tester.tap(find.text('Agregar a la cuenta'));
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'Monto manual: resta, = y evalúa al agregar con operación pendiente',
    (tester) async {
      final agregados = <(double, String)>[];
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pumpPad(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: ManualAmountPad(
              onAdd: (monto, concepto) => agregados.add((monto, concepto)),
            ),
          ),
        ),
      );

      // 35 - 10 = 25 en vivo y con "=".
      await _escribir(tester, '35');
      await _operacion(tester, '-');
      await _escribir(tester, '10');
      expect(find.text('35 - 10'), findsOneWidget);
      expect(find.text('\$25.00'), findsOneWidget);

      await _operacion(tester, '=');
      expect(find.text('35 - 10'), findsOneWidget);
      expect(find.text('\$25.00'), findsOneWidget);

      await _agregar(tester);
      expect(agregados, [(25.0, 'Venta rápida')]);
      expect(find.text('\$0.00'), findsOneWidget);

      // 80 - 15 pendiente: "Agregar a la cuenta" evalúa y agrega 65.
      await _escribir(tester, '80');
      await _operacion(tester, '-');
      await _escribir(tester, '15');
      expect(find.text('80 - 15'), findsOneWidget);
      expect(find.text('\$65.00'), findsOneWidget);

      await _agregar(tester);
      expect(agregados.last, (65.0, 'Venta rápida'));
      expect(agregados.length, 2);
      expect(find.text('\$0.00'), findsOneWidget);
    },
  );

  testWidgets('Monto manual: divide, bloquea entre 0 y permite corregir', (
    tester,
  ) async {
    final agregados = <double>[];
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpPad(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: ManualAmountPad(onAdd: (monto, _) => agregados.add(monto)),
        ),
      ),
    );

    // 35 ÷ 2 = 17.50 y se agrega aun sin presionar "=".
    await _escribir(tester, '35');
    await _operacion(tester, '÷');
    await _escribir(tester, '2');
    expect(find.text('35 ÷ 2'), findsOneWidget);
    expect(find.text('\$17.50'), findsOneWidget);

    await _agregar(tester);
    expect(agregados, [17.5]);
    expect(find.text('\$0.00'), findsOneWidget);

    // 10 ÷ 0: aviso inmediato, conserva el valor y no agrega nada.
    await _escribir(tester, '10');
    await _operacion(tester, '÷');
    await _escribir(tester, '0');
    expect(find.text('10 ÷ 0'), findsNothing);
    expect(find.text('No se puede dividir entre 0'), findsOneWidget);
    expect(find.text('\$10.00'), findsOneWidget);

    await _operacion(tester, '=');
    expect(find.text('No se puede dividir entre 0'), findsOneWidget);

    await _agregar(tester);
    expect(agregados, [17.5]);
    expect(find.text('No se puede dividir entre 0'), findsOneWidget);

    // Corrige el divisor: 10 ÷ 2 = 5 y ya permite agregar.
    await _tapKey(tester, 'manual-key-⌫');
    await _escribir(tester, '2');
    expect(find.text('No se puede dividir entre 0'), findsNothing);
    expect(find.text('10 ÷ 2'), findsOneWidget);
    expect(find.text('\$5.00'), findsOneWidget);

    await _agregar(tester);
    expect(agregados, [17.5, 5.0]);
    expect(find.text('\$0.00'), findsOneWidget);
  });

  testWidgets('Monto manual: impide agregar resultados menores o iguales a 0', (
    tester,
  ) async {
    final agregados = <double>[];
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpPad(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: ManualAmountPad(onAdd: (monto, _) => agregados.add(monto)),
        ),
      ),
    );

    await _escribir(tester, '10');
    await _operacion(tester, '-');
    await _escribir(tester, '25');
    expect(find.text('10 - 25'), findsOneWidget);
    expect(find.text('-\$15.00'), findsOneWidget);

    await _agregar(tester);
    expect(agregados, isEmpty);
    expect(find.text('El total debe ser mayor que 0'), findsOneWidget);

    // Corrige 25 -> 2: 10 - 2 = 8 sí se agrega.
    await _tapKey(tester, 'manual-key-⌫');
    expect(find.text('10 - 2'), findsOneWidget);
    expect(find.text('\$8.00'), findsOneWidget);
    await _agregar(tester);
    expect(agregados, [8.0]);

    // Resultado exactamente 0 tampoco se agrega.
    await _escribir(tester, '10');
    await _operacion(tester, '-');
    await _escribir(tester, '10');
    expect(find.text('\$0.00'), findsOneWidget);
    await _agregar(tester);
    expect(agregados, [8.0]);
    expect(find.text('El total debe ser mayor que 0'), findsOneWidget);
  });

  testWidgets(
    'Monto manual: barra de operaciones cabe en móvil con toque cómodo',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pumpPad(
        tester,
        Scaffold(
          body: SingleChildScrollView(child: ManualAmountPad(onAdd: (_, _) {})),
        ),
      );

      expect(tester.takeException(), isNull);
      for (final key in const [
        'manual-op-+',
        'manual-op--',
        'manual-op-÷',
        'manual-op-=',
      ]) {
        final boton = find.byKey(ValueKey(key));
        expect(boton, findsOneWidget);
        final tamano = tester.getSize(boton);
        expect(tamano.height, greaterThanOrEqualTo(48));
        expect(tamano.width, greaterThanOrEqualTo(48));
      }
      expect(find.text('Sumar'), findsOneWidget);
      expect(find.text('Restar'), findsOneWidget);
      expect(find.text('Dividir'), findsOneWidget);
      expect(find.text('Calcular'), findsOneWidget);
      expect(find.text('+ Sumar'), findsNothing);
    },
  );

  testWidgets(
    'Calculadora manual oculta la burbuja IA y la restaura al cerrar',
    (tester) async {
      final navigatorKey = GlobalKey<NavigatorState>();
      final mostrarCalculadora = ValueNotifier<bool>(true);
      final api = ApiService();
      addTearDown(mostrarCalculadora.dispose);
      addTearDown(api.dispose);
      AssistantBridge.instance.registrar(
        'prueba-burbuja-manual',
        AssistantContexto(
          cuenta: Cuenta(),
          catalogo: () => const [],
          api: api,
          refrescar: () {},
        ),
      );
      addTearDown(
        () => AssistantBridge.instance.desregistrar('prueba-burbuja-manual'),
      );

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
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: mostrarCalculadora,
              builder: (context, mostrar, _) => mostrar
                  ? SingleChildScrollView(
                      child: ManualAmountPad(onAdd: (_, _) {}),
                    )
                  : const Center(child: Text('calculadora cerrada')),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(AssistantBridge.instance.burbujaOculta, isTrue);
      expect(find.byKey(const ValueKey('assistant-bubble-face')), findsNothing);

      // Los botones nuevos responden sin que la burbuja intercepte el toque.
      await _escribir(tester, '35');
      await _operacion(tester, '-');
      await _escribir(tester, '10');
      expect(find.text('35 - 10'), findsOneWidget);
      expect(find.text('\$25.00'), findsOneWidget);

      mostrarCalculadora.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(AssistantBridge.instance.burbujaOculta, isFalse);
      expect(
        find.byKey(const ValueKey('assistant-bubble-face')),
        findsOneWidget,
      );
    },
  );
}
