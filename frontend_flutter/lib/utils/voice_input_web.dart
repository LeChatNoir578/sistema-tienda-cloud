import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// `true` si el navegador expone SpeechRecognition (con el shim de
/// `index.html` que cubre `webkitSpeechRecognition`).
bool get voiceSupported {
  try {
    return web.window.hasProperty('SpeechRecognition'.toJS).toDart;
  } catch (_) {
    return false;
  }
}

@JS('SpeechRecognition')
extension type _SpeechRecognition._(JSObject _) implements JSObject {
  external factory _SpeechRecognition();
  external set lang(String value);
  external set continuous(bool value);
  external set interimResults(bool value);
  external set maxAlternatives(int value);
  external void start();
  external void stop();
  external void abort();
  external set onresult(JSFunction value);
  external set onerror(JSFunction value);
  external set onend(JSFunction value);
}

@JS()
extension type _SpeechEvent._(JSObject _) implements JSObject {
  external int get resultIndex;
  external _SpeechResultList get results;
}

@JS()
extension type _SpeechResultList._(JSObject _) implements JSObject {
  external int get length;
  external _SpeechResult item(int index);
}

@JS()
extension type _SpeechResult._(JSObject _) implements JSObject {
  external int get length;
  external bool get isFinal;
  external _SpeechAlternative item(int index);
}

@JS()
extension type _SpeechAlternative._(JSObject _) implements JSObject {
  external String get transcript;
}

@JS()
extension type _SpeechError._(JSObject _) implements JSObject {
  external String get error;
}

/// Dictado con la Web Speech API: el audio se procesa en el navegador,
/// nunca se envía al servidor.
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

  _SpeechRecognition? _rec;
  bool _escuchando = false;
  String _texto = '';

  bool get escuchando => _escuchando;

  Future<void> start({required String idioma}) async {
    if (!voiceSupported) {
      onError('Activa el permiso de micrófono en tu navegador para dictar.');
      return;
    }
    await stop();
    try {
      final rec = _SpeechRecognition();
      _rec = rec;
      rec.lang = idioma;
      rec.continuous = true;
      rec.interimResults = true;
      rec.maxAlternatives = 1;
      _texto = '';

      rec.onresult = ((_SpeechEvent evento) {
        final resultados = evento.results;
        final finalBuf = StringBuffer();
        final interimBuf = StringBuffer();
        for (var i = 0; i < resultados.length; i++) {
          final resultado = resultados.item(i);
          final texto = resultado.item(0).transcript.trim();
          if (texto.isEmpty) {
            continue;
          }
          if (resultado.isFinal) {
            finalBuf.write(' $texto');
          } else {
            interimBuf.write(' $texto');
          }
        }
        _texto = '${finalBuf.toString()} ${interimBuf.toString()}'.trim();
        onTexto(_texto);
      }).toJS;

      rec.onerror = ((_SpeechError error) {
        final codigo = error.error;
        if (codigo == 'not-allowed' || codigo == 'service-not-allowed') {
          onError(
            'Activa el permiso de micrófono en tu navegador para dictar.',
          );
        } else if (codigo != 'no-speech' && codigo != 'aborted') {
          onError('No se pudo escuchar. Intenta de nuevo.');
        }
      }).toJS;

      rec.onend = (() {
        _escuchando = false;
        onEnd?.call();
      }).toJS;

      rec.start();
      _escuchando = true;
    } catch (_) {
      onError('Activa el permiso de micrófono en tu navegador para dictar.');
    }
  }

  Future<void> stop() async {
    final rec = _rec;
    _rec = null;
    if (rec != null) {
      try {
        rec.stop();
      } catch (_) {
        // Ya estaba detenido.
      }
    }
    if (_escuchando) {
      _escuchando = false;
      if (_texto.trim().isNotEmpty) {
        onFinal(_texto.trim());
      }
      onEnd?.call();
    }
  }

  void dispose() {
    stop();
  }
}
