{{flutter_js}}
{{flutter_build_config}}

(function () {
  // La versión se define en web/index.html (meta app-version). Se agrega como
  // query a main.dart.js para que el navegador nunca reutilice el bundle viejo
  // con el mismo nombre tras publicar una versión nueva.
  var version = (typeof window !== 'undefined' && window.__MALIFE_APP_VERSION__) || '2.50.0';
  try {
    var builds = (_flutter.buildConfig && _flutter.buildConfig.builds) || [];
    for (var i = 0; i < builds.length; i++) {
      var path = builds[i].mainJsPath || 'main.dart.js';
      if (path.indexOf('v=') === -1) {
        builds[i].mainJsPath =
          path + (path.indexOf('?') === -1 ? '?' : '&') + 'v=' + encodeURIComponent(version);
      }
    }
  } catch (e) {}

  // Sin service worker: Flutter lo deprecó y podía servir builds viejos.
  _flutter.loader.load({});
})();
