import 'dart:convert';

import 'package:web/web.dart' as web;

/// Descarga un archivo de texto en el navegador sin dependencias externas.
void descargarArchivo(String nombre, String contenido, String mime) {
  final base64Data = base64Encode(utf8.encode(contenido));
  final anchor = web.HTMLAnchorElement()
    ..href = 'data:$mime;charset=utf-8;base64,$base64Data'
    ..download = nombre;
  anchor.click();
}

/// Descarga bytes (PDF, imágenes) en el navegador.
void descargarBytes(String nombre, List<int> bytes, String mime) {
  final anchor = web.HTMLAnchorElement()
    ..href = 'data:$mime;base64,${base64Encode(bytes)}'
    ..download = nombre;
  anchor.click();
}
