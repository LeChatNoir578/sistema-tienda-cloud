import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Grabación ligera con MediaRecorder (WebM/Opus) para enviarla a transcribir.
class AudioRecorder {
  web.MediaRecorder? _recorder;
  web.MediaStream? _stream;
  final List<web.Blob> _chunks = <web.Blob>[];
  Completer<Uint8List?>? _listo;

  bool get grabando => _recorder != null;

  /// Pide permiso de micrófono y empieza a grabar. `false` si no se pudo.
  Future<bool> start() async {
    if (_recorder != null) {
      return true;
    }
    try {
      final stream = await web.window.navigator.mediaDevices
          .getUserMedia(web.MediaStreamConstraints(audio: true.toJS))
          .toDart;
      _stream = stream;
      _chunks.clear();

      web.MediaRecorder recorder;
      try {
        recorder = web.MediaRecorder(
          stream,
          web.MediaRecorderOptions(mimeType: 'audio/webm;codecs=opus'),
        );
      } catch (_) {
        recorder = web.MediaRecorder(stream);
      }

      recorder.ondataavailable = ((web.BlobEvent evento) {
        if (evento.data.size > 0) {
          _chunks.add(evento.data);
        }
      }).toJS;

      recorder.onstop = (() {
        final tipo = recorder.mimeType.isEmpty
            ? 'audio/webm'
            : recorder.mimeType;
        final partes = <JSAny>[..._chunks].toJS;
        final blob = web.Blob(partes, web.BlobPropertyBag(type: tipo));
        final lector = web.FileReader();
        lector.onloadend = (() {
          final resultado = lector.result;
          if (resultado != null && resultado.isA<JSArrayBuffer>()) {
            final bytes = (resultado as JSArrayBuffer).toDart.asUint8List();
            _listo?.complete(bytes);
          } else {
            _listo?.complete(null);
          }
        }).toJS;
        lector.readAsArrayBuffer(blob);
      }).toJS;

      recorder.start();
      _recorder = recorder;
      return true;
    } catch (_) {
      _limpiar();
      return false;
    }
  }

  /// Detiene la grabación y devuelve el audio (o `null`).
  Future<Uint8List?> stop() async {
    final recorder = _recorder;
    if (recorder == null) {
      return null;
    }
    _listo = Completer<Uint8List?>();
    try {
      recorder.stop();
    } catch (_) {
      _listo?.complete(null);
    }
    _detenerPistas();
    _recorder = null;
    return _listo!.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () => null,
    );
  }

  void dispose() {
    try {
      _recorder?.stop();
    } catch (_) {
      // Ya estaba detenido.
    }
    _detenerPistas();
    _recorder = null;
  }

  void _detenerPistas() {
    try {
      for (final pista in _stream?.getTracks().toDart ?? const []) {
        pista.stop();
      }
    } catch (_) {
      // Sin pistas activas.
    }
    _stream = null;
  }

  void _limpiar() {
    _detenerPistas();
    _recorder = null;
  }
}

String get audioMime => 'audio/webm';
String get audioExtension => 'webm';
