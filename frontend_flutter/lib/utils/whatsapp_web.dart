import 'package:web/web.dart' as web;

/// Abre WhatsApp con el mensaje; si hay teléfono, directo a ese chat.
bool abrirWhatsApp(String mensaje, {String? telefono}) {
  final numero = (telefono ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  final destino = numero.isEmpty ? '' : numero;
  final url = 'https://wa.me/$destino?text=${Uri.encodeComponent(mensaje)}';
  web.window.open(url, '_blank');
  return true;
}
