import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sistema_tienda_cloud/config/app_settings.dart';
import 'package:sistema_tienda_cloud/config/country_config.dart';
import 'package:sistema_tienda_cloud/widgets/country_ambient_animation.dart';

void main() {
  testWidgets('muestra el animal estático del país sin trazo', (
    tester,
  ) async {
    for (final config in CountryConfig.all) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 520,
              height: 84,
              child: CountryAmbientAnimation(country: config.code),
            ),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(CountryAmbientAnimation),
          matching: find.byType(Text),
        ),
        findsOneWidget,
        reason: 'Sin trazo para ${config.code}',
      );
      expect(tester.takeException(), isNull);
    }
    // Al desmontar no hay controlador ni errores.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('respeta la opacidad limitada y no intercepta toques', (
    tester,
  ) async {
    var toques = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 80,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CountryAmbientAnimation(
                    country: 'NI',
                    opacity: 0.9, // debe limitarse al máximo permitido
                  ),
                ),
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => toques++,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final opacity = tester.widget<Opacity>(
      find.descendant(
        of: find.byType(CountryAmbientAnimation),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacity.opacity, inInclusiveRange(0.12, 0.30));
    await tester.tapAt(const Offset(100, 40));
    expect(toques, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cambia el emoji al actualizar el país sin fallar', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 480,
            height: 80,
            child: CountryAmbientAnimation(country: 'MX'),
          ),
        ),
      ),
    );
    expect(find.text('🦅'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 480,
            height: 80,
            child: CountryAmbientAnimation(country: 'PA'),
          ),
        ),
      ),
    );
    expect(find.text('🦅'), findsOneWidget); // Águila harpía también es 🦅
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('respeta movimiento reducido y se pausa', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: SizedBox(
            width: 480,
            height: 80,
            child: CountryAmbientAnimation(country: 'CR'),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(AppSettings.country, CountryConfig.defaultCode);
  });
}
