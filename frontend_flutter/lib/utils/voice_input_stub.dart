import 'package:flutter/foundation.dart';

/// `false` fuera de la web o si el navegador no lo soporta.
bool get voiceSupported => false;

/// Implementación vacía: avisa que el dictado no está disponible.
class VoiceInput {
  VoiceInput({
    required this.onTexto,
    required this.onFinal,
    required this.onError,
  });

  final ValueChanged<String> onTexto;
  final ValueChanged<String> onFinal;
  final ValueChanged<String> onError;

  bool get escuchando => false;

  Future<void> start({required String idioma}) async {
    onError('Activa el permiso de micrófono en tu navegador para dictar.');
  }

  Future<void> stop() async {}

  void dispose() {}
}
