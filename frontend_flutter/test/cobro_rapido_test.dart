import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sistema_tienda_cloud/screens/cobro_rapido_screen.dart';

void main() {
  testWidgets('Calculadora de cobro rápido muestra el diseño mínimo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: CobroRapidoScreen()),
    );
    await tester.pump();

    // Encabezado: botón cerrar, título, selector de país y acciones.
    expect(find.text('X'), findsOneWidget);
    expect(find.textContaining('MaLife'), findsOneWidget);
    expect(find.textContaining('COBRAR'), findsWidgets);
    expect(find.text('Fiado / Libreta'), findsOneWidget);
    expect(find.text('Agregar a Ticket / Guardar'), findsOneWidget);

    // Detalle: campo de nota y chips "Paga con:".
    expect(
      find.text('+ Agregar producto sin código / nota rápida'),
      findsOneWidget,
    );
    expect(find.text('Paga con:'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
    expect(find.text('200'), findsOneWidget);
    expect(find.text('500'), findsOneWidget);
    expect(find.text('Exacto'), findsOneWidget);

    // Atajos y teclado estático.
    expect(find.text('+10'), findsOneWidget);
    expect(find.text('+20'), findsOneWidget);
    expect(find.text('+50'), findsOneWidget);
    expect(find.text('+100'), findsOneWidget);
    for (final tecla in [
      '7', '8', '9', '4', '5', '6', '1', '2', '3', 'C', '00', '.', '⌫',
    ]) {
      expect(find.text(tecla), findsOneWidget);
    }
    expect(find.text('+'), findsOneWidget);
    expect(find.text('-'), findsOneWidget);
  });
}
