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

String _expresionTexto(WidgetTester tester) {
  final texto = tester.widget<Text>(
    find.byKey(const ValueKey('manual-pad-expresion')),
  );
  return texto.data ?? '';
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

  testWidgets(
    'Monto manual: multiplica, reemplaza operador pendiente y limpia con C',
    (tester) async {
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

      // 35 + y luego ×: reemplaza el operador pendiente antes del segundo número.
      await _escribir(tester, '35');
      await _operacion(tester, '+');
      expect(find.text('35 +'), findsOneWidget);
      await _operacion(tester, '×');
      expect(find.text('35 +'), findsNothing);
      expect(find.text('35 ×'), findsOneWidget);
      expect(find.text('\$35.00'), findsOneWidget);

      await _escribir(tester, '3');
      expect(find.text('35 × 3'), findsOneWidget);
      expect(find.text('\$105.00'), findsOneWidget);
      await _operacion(tester, '=');
      expect(find.text('35 × 3'), findsOneWidget);
      expect(find.text('\$105.00'), findsOneWidget);
      await _agregar(tester);
      expect(agregados, [105.0]);
      expect(_expresionTexto(tester), '0');
      expect(find.text('\$0.00'), findsOneWidget);

      // 120 - 15 = 105 y C limpia número, operador y expresión.
      await _escribir(tester, '120');
      await _operacion(tester, '-');
      await _escribir(tester, '15');
      expect(find.text('120 - 15'), findsOneWidget);
      expect(find.text('\$105.00'), findsOneWidget);
      await _operacion(tester, 'C');
      expect(_expresionTexto(tester), '0');
      expect(find.text('\$0.00'), findsOneWidget);
      expect(find.text('120 - 15'), findsNothing);

      // 80 ÷ 4 = 20 y C después de un resultado también reinicia.
      await _escribir(tester, '80');
      await _operacion(tester, '÷');
      await _escribir(tester, '4');
      expect(find.text('80 ÷ 4'), findsOneWidget);
      expect(find.text('\$20.00'), findsOneWidget);
      await _operacion(tester, '=');
      expect(find.text('\$20.00'), findsOneWidget);
      await _operacion(tester, 'C');
      expect(_expresionTexto(tester), '0');
      expect(find.text('\$0.00'), findsOneWidget);

      // C tras un aviso de división entre 0 también lo limpia.
      await _escribir(tester, '9');
      await _operacion(tester, '÷');
      await _escribir(tester, '0');
      expect(find.text('No se puede dividir entre 0'), findsOneWidget);
      await _operacion(tester, 'C');
      expect(find.text('No se puede dividir entre 0'), findsNothing);
      expect(_expresionTexto(tester), '0');
      expect(find.text('\$0.00'), findsOneWidget);
      expect(agregados, [105.0]);
    },
  );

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
    'Monto manual: ⌫ quita un operador pendiente sin segundo número',
    (tester) async {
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

      await _escribir(tester, '35');
      expect(find.text('35'), findsOneWidget);
      await _operacion(tester, '-');
      expect(find.text('35 -'), findsOneWidget);

      await _tapKey(tester, 'manual-key-⌫');
      expect(find.text('35 -'), findsNothing);
      expect(find.text('35'), findsOneWidget);
      expect(find.text('\$35.00'), findsOneWidget);

      await _agregar(tester);
      expect(agregados, [35.0]);
    },
  );

  testWidgets(
    'Monto manual: agregar con operador pendiente sin segundo número descarta el operador',
    (tester) async {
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

      await _escribir(tester, '35');
      await _operacion(tester, '-');
      expect(find.text('35 -'), findsOneWidget);

      await _agregar(tester);
      expect(agregados, [35.0]);
    },
  );

  testWidgets(
    'Monto manual: = con operador pendiente sin segundo número deja el primer número como resultado',
    (tester) async {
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

      await _escribir(tester, '35');
      await _operacion(tester, '-');
      expect(find.text('35 -'), findsOneWidget);

      await _operacion(tester, '=');
      expect(find.text('35 -'), findsNothing);
      expect(find.text('35'), findsOneWidget);
      expect(find.text('\$35.00'), findsOneWidget);

      await _agregar(tester);
      expect(agregados, [35.0]);
    },
  );

  testWidgets(
    'Monto manual: barra de operaciones cabe en móvil con toque cómodo',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pumpPad(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: Center(
              child: SizedBox(
                // Ancho útil del diálogo de cobro en un teléfono de 390 px.
                width: 334,
                child: ManualAmountPad(onAdd: (_, _) {}),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      for (final key in const [
        'manual-op-C',
        'manual-op-+',
        'manual-op--',
        'manual-op-×',
        'manual-op-÷',
        'manual-op-=',
      ]) {
        final boton = find.byKey(ValueKey(key));
        expect(boton, findsOneWidget);
        final tamano = tester.getSize(boton);
        expect(tamano.height, greaterThanOrEqualTo(48));
        expect(tamano.width, greaterThanOrEqualTo(48));
      }
      expect(find.text('Limpiar'), findsOneWidget);
      expect(find.text('Sumar'), findsOneWidget);
      expect(find.text('Restar'), findsOneWidget);
      expect(find.text('Multiplicar'), findsOneWidget);
      expect(find.text('Dividir'), findsOneWidget);
      expect(find.text('Calcular'), findsOneWidget);
      expect(find.text('+ Sumar'), findsNothing);
      expect(find.byKey(const ValueKey('manual-key-⌫')), findsOneWidget);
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

      // Los botones nuevos (×, C, etc.) responden sin que la burbuja intercepte.
      await _escribir(tester, '35');
      await _operacion(tester, '×');
      await _escribir(tester, '3');
      expect(find.text('35 × 3'), findsOneWidget);
      expect(find.text('\$105.00'), findsOneWidget);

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
