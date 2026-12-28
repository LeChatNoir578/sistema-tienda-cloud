import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Abre cámara o galería y devuelve la foto comprimida (JPEG 0.65, máx 600 px).
///
/// La compresión ocurre en el navegador con `canvas`, así no se envía una
/// imagen pesada al backend ni se gasta cuota de MongoDB Atlas. En web la
/// cámara usa `capture="environment"` y la galería permite elegir cualquier
/// imagen del dispositivo.
Future<String?> elegirFotoComprimida({
  bool usarCamara = false,
  int maxLado = 600,
  double calidad = 0.65,
}) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/*';
  if (usarCamara) {
    input.setAttribute('capture', 'environment');
  }
  web.document.body?.appendChild(input);

  final listo = Completer<String?>();

  void terminar(String? valor) {
    if (!listo.isCompleted) {
      listo.complete(valor);
    }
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
      if (resultado == null || !resultado.isA<JSString>()) {
        terminar(null);
        return;
      }
      final imagen = web.HTMLImageElement();
      imagen.onload = (() {
        try {
          final ancho = imagen.naturalWidth;
          final alto = imagen.naturalHeight;
          final mayor = ancho > alto ? ancho : alto;
          final limite = maxLado <= 0 ? 600 : maxLado;
          final escala = mayor > limite ? limite / mayor : 1.0;
          final canvas = web.HTMLCanvasElement()
            ..width = (ancho * escala).round()
            ..height = (alto * escala).round();
          final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
          if (ctx == null) {
            terminar(null);
            return;
          }
          ctx.drawImage(
            imagen,
            0,
            0,
            canvas.width.toDouble(),
            canvas.height.toDouble(),
          );
          terminar(
            canvas.toDataURL(
              'image/jpeg',
              calidad.clamp(0.1, 1.0).toDouble().toJS,
            ),
          );
        } catch (_) {
          terminar(null);
        }
      }).toJS;
      imagen.src = (resultado as JSString).toDart;
    }).toJS;
    lector.readAsDataURL(archivo);
  }).toJS;

  input.click();
  return listo.future.timeout(
    const Duration(minutes: 2),
    onTimeout: () => null,
  );
}
