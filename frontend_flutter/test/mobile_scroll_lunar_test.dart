import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sistema_tienda_cloud/config/screen_theme.dart';
import 'package:sistema_tienda_cloud/screens/dashboard_screen.dart';
import 'package:sistema_tienda_cloud/screens/login_screen.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/utils/categorias.dart';
import 'package:sistema_tienda_cloud/widgets/category_dropdown.dart';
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
  testWidgets(
    'Mobile dashboard scrolls to search + scan without overflow errors',
    (tester) async {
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
      expect(find.text('Pastillas'), findsOneWidget);
      expect(find.text('Focos'), findsOneWidget);
      expect(find.text('Bimbo'), findsOneWidget);
      expect(find.text('Sabritas'), findsOneWidget);
      expect(find.text('Sabritas Leo'), findsOneWidget);
      expect(find.text('Barcel'), findsOneWidget);
      expect(find.text('Galletas Gamesa'), findsOneWidget);
      expect(find.text('Tortillas en general'), findsOneWidget);
      expect(find.text('Coca-Cola'), findsOneWidget);
      expect(find.text('Pepsi'), findsOneWidget);
      expect(find.text('General / Otros'), findsOneWidget);

      await tester.tap(find.text('Coca-Cola').last);
      await tester.pump();
      expect(selected, 'Coca-Cola');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Lunar Stillness palette constants', (tester) async {
    expect(AppTheme.velvetBlack, const Color(0xFF0D0E15));
    expect(AppTheme.velvetSurface, const Color(0xFF262C3E));
    expect(AppTheme.glassSurface, const Color(0xFF262C3E));
    expect(AppTheme.sand, const Color(0xFFD8BCA8));
    expect(AppTheme.sandLight, const Color(0xFFF2ECE4));
    expect(AppTheme.slateSecondary, const Color(0xFF404457));
    expect(AppTheme.silverMuted, const Color(0xFF92827F));
    expect(AppTheme.roseMuted, const Color(0xFFAE968D));
    expect(AppTheme.borderMuted, const Color(0xFF7D7477));
  });

  testWidgets('Moon icon replaces storefront in dashboard + login headers',
      (tester) async {
    await _pump(tester, const DashboardScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.nightlight_round), findsWidgets);
    expect(find.byIcon(Icons.storefront_rounded), findsNothing);
  });

  testWidgets('Moon icon replaces Flutter/storefront logo in login header',
      (tester) async {
    await _pump(tester, const LoginScreen());
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.nightlight_round), findsWidgets);
    expect(find.byIcon(Icons.storefront_rounded), findsNothing);
  });
}
