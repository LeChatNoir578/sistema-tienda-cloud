/// Versión visible de MaLife.
///
/// Mantener sincronizada con `pubspec.yaml`, `web/index.html`
/// (`app-version`/`app-build`), `web/flutter_bootstrap.js` y el backend.
class AppVersion {
  AppVersion._();

  static const String version = '2.50.0';
  static const String build = '2';
  static const String full = 'v$version+$build';
  static const String label = 'v$version';
  static const String display = 'MaLife $label · build $build';
}
