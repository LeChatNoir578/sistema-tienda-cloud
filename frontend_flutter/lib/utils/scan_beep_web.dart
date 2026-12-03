import 'dart:js_interop';

@JS('__scanBeep')
external void _scanBeepJS();

/// Bip corto de caja registradora con Web Audio API (sin archivos externos).
void playScanBeep() {
  try {
    _scanBeepJS();
  } catch (_) {
    // Si el navegador no expone AudioContext, simplemente no suena.
  }
}
