import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Abre el selector de archivos y devuelve su contenido de texto.
Future<String?> elegirArchivoTexto({
  String accept = '.json,application/json',
}) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = accept;
  web.document.body?.appendChild(input);

  final listo = Completer<String?>();

  void terminar(String? valor) {
    if (!listo.isCompleted) listo.complete(valor);
    try {
      input.remove();
    } catch (_) {
      // Ya estaba fuera del DOM.
    }
  }

  input.onchange = ((web.Event _) {
    final archivos = input.files;
    if (archivos == null || archivos.length == 0) {
      terminar(null);
      return;
    }
    final archivo = archivos.item(0);
    if (archivo == null) {
      terminar(null);
      return;
    }
    final lector = web.FileReader();
    lector.onload = (() {
      final resultado = lector.result;
      if (resultado != null && resultado.isA<JSString>()) {
        terminar((resultado as JSString).toDart);
      } else {
        terminar(null);
      }
    }).toJS;
    lector.onerror = ((web.Event _) => terminar(null)).toJS;
    lector.readAsText(archivo);
  }).toJS;

  input.click();
  return listo.future.timeout(
    const Duration(minutes: 2),
    onTimeout: () => null,
  );
}
