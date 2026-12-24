import 'package:web/web.dart' as web;

import 'whatsapp_stub.dart';

/// Abre WhatsApp con el mensaje; si hay teléfono, directo a ese chat.
bool abrirWhatsApp(String mensaje, {String? telefono}) {
  final url = enlaceWhatsApp(mensaje, telefono: telefono);
  web.window.open(url, '_blank');
  return true;
}
