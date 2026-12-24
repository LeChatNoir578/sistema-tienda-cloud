/// No-op fuera de la web.
bool abrirWhatsApp(String mensaje, {String? telefono}) => false;

/// Arma el enlace de WhatsApp con el destino en dígitos y el texto codificado.
String enlaceWhatsApp(String mensaje, {String? telefono}) {
  final destino = (telefono ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  return 'https://wa.me/$destino?text=${Uri.encodeComponent(mensaje)}';
}
