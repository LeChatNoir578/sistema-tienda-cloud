import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sistema_tienda_cloud/config/app_version.dart';
import 'package:sistema_tienda_cloud/theme/app_theme.dart';
import 'package:sistema_tienda_cloud/widgets/version_badge.dart';

void main() {
  test('pubspec, AppVersion y web/index.html comparten la misma versión', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml debe tener version x.y.z+n');
    expect(match!.group(1), AppVersion.version);
    expect(match.group(2), AppVersion.build);

    final index = File('web/index.html').readAsStringSync();
    expect(
      index,
      contains('name="app-version" content="${AppVersion.version}"'),
    );
    expect(index, contains('name="app-build" content="${AppVersion.build}"'));
    expect(index, contains("APP_VERSION = '${AppVersion.version}'"));
    expect(index, contains("APP_BUILD = '${AppVersion.build}'"));
    // Limpia service workers/cachés viejos y recarga si version.json cambió.
    expect(index, contains('serviceWorker.getRegistrations'));
    expect(index, contains('caches.delete'));
    expect(index, contains('version.json'));
    expect(index, contains("cache: 'no-store'"));
    expect(index, contains("versioned('flutter_bootstrap.js')"));
  });

  test(
    'flutter_bootstrap.js versiona main.dart.js y no registra service worker',
    () {
      final bootstrap = File('web/flutter_bootstrap.js').readAsStringSync();
      expect(bootstrap, contains('{{flutter_js}}'));
      expect(bootstrap, contains('{{flutter_build_config}}'));
      expect(bootstrap, contains('mainJsPath'));
      expect(bootstrap, contains('encodeURIComponent(version)'));
      expect(bootstrap, contains('_flutter.loader.load({})'));
      expect(bootstrap, isNot(contains('serviceWorkerSettings')));
      expect(bootstrap, contains(AppVersion.version));
    },
  );

  test('render.yaml desactiva caché HTTP vieja del sitio Flutter Web', () {
    final render = File('../render.yaml').readAsStringSync();
    expect(render, contains('name: Cache-Control'));
    expect(render, contains('no-cache, no-store, must-revalidate'));
  });

  testWidgets('AppVersionLabel muestra la versión y build actuales', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: Center(child: AppVersionLabel())),
      ),
    );
    expect(find.text(AppVersion.display), findsOneWidget);
    expect(AppVersion.display, contains('v2.50.0'));
  });
}
