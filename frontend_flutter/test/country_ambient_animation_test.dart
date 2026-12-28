import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sistema_tienda_cloud/config/app_settings.dart';
import 'package:sistema_tienda_cloud/config/country_config.dart';
import 'package:sistema_tienda_cloud/widgets/country_ambient_animation.dart';

void main() {
  testWidgets('dibuja la micro-animación para todos los países soportados', (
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
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.descendant(
          of: find.byType(CountryAmbientAnimation),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
        reason: 'Sin trazo para ${config.code}',
      );
      expect(tester.takeException(), isNull);
    }
    // Al desmontar se libera el AnimationController sin errores.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('respeta la opacidad baja y no intercepta toques', (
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
    expect(opacity.opacity, inInclusiveRange(0.12, 0.22));
    await tester.tapAt(const Offset(100, 40));
    expect(toques, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cambia de trazo al actualizar el país sin fallar', (tester) async {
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
    await tester.pump(const Duration(milliseconds: 400));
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
    await tester.pump(const Duration(milliseconds: 400));
    final config = CountryConfig.byCode('PA');
    expect(config.accentColor, const Color(0xFFFBBF24));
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
