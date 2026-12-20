import 'package:web/web.dart' as web;

/// Abre WhatsApp (web o app) con un mensaje listo para enviar.
bool abrirWhatsApp(String mensaje) {
  final url = 'https://wa.me/?text=${Uri.encodeComponent(mensaje)}';
  web.window.open(url, '_blank');
  return true;
}
