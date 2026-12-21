import 'package:flutter/foundation.dart';

/// `false` fuera de la web o si el navegador no lo soporta.
bool get voiceSupported => false;

/// Implementación vacía: avisa que el dictado no está disponible.
class VoiceInput {
  VoiceInput({
    required this.onTexto,
    required this.onFinal,
    required this.onError,
    this.onEnd,
  });

  final ValueChanged<String> onTexto;
  final ValueChanged<String> onFinal;
  final ValueChanged<String> onError;

  /// Se llama cuando el dictado termina (para reiniciar el botón).
  final VoidCallback? onEnd;

  bool get escuchando => false;

  Future<void> start({required String idioma}) async {
    onError('Activa el permiso de micrófono en tu navegador para dictar.');
  }

  Future<void> stop() async {}

  void dispose() {}
}
