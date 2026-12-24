import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Grabación ligera con MediaRecorder (WebM/Opus o MP4/AAC en móviles) para
/// enviarla a transcribir.
class AudioRecorder {
  /// Se llama al detectar ~2 s de silencio tras haber hablado.
  void Function()? onSilence;

  web.MediaRecorder? _recorder;
  web.MediaStream? _stream;
  web.AudioContext? _contexto;
  web.AnalyserNode? _analizador;
  Timer? _monitor;
  bool _hablo = false;
  DateTime? _silencioDesde;
  final List<web.Blob> _chunks = <web.Blob>[];
  Completer<Uint8List?>? _listo;
  String _mimeGrabado = audioMime;

  bool get grabando => _recorder != null;

  /// Tipo MIME real del último audio grabado (p. ej. audio/mp4 en iOS).
  String get mimeGrabado => _mimeGrabado;

  /// Extensión coherente con [mimeGrabado] para el archivo que va al backend.
  String get extensionGrabado {
    final mime = _mimeGrabado.toLowerCase();
    if (mime.contains('mp4') || mime.contains('m4a')) return 'm4a';
    if (mime.contains('ogg')) return 'ogg';
    if (mime.contains('wav')) return 'wav';
    if (mime.contains('mpeg') || mime.contains('mp3')) return 'mp3';
    return 'webm';
  }

  /// Umbral RMS bajo: ruido de fondo normal no cuenta como voz.
  static const double _umbral = 0.02;
  static const Duration _silencioParaCortar = Duration(seconds: 2);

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
      _mimeGrabado = audioMime;

      web.MediaRecorder recorder;
      try {
        recorder = web.MediaRecorder(
          stream,
          web.MediaRecorderOptions(mimeType: 'audio/webm;codecs=opus'),
        );
      } catch (_) {
        // Safari/iOS no soporta WebM: el navegador elige MP4/AAC.
        recorder = web.MediaRecorder(stream);
      }

      recorder.ondataavailable = ((web.BlobEvent evento) {
        if (evento.data.size > 0) {
          _chunks.add(evento.data);
        }
      }).toJS;

      recorder.onstop = (() {
        final tipo = recorder.mimeType.isEmpty
            ? _mimeGrabado
            : recorder.mimeType;
        _mimeGrabado = tipo;
        final partes = <JSAny>[..._chunks].toJS;
        final blob = web.Blob(partes, web.BlobPropertyBag(type: tipo));
        final lector = web.FileReader();
        lector.onloadend = (() {
          final resultado = lector.result;
          Uint8List? bytes;
          if (resultado != null && resultado.isA<JSArrayBuffer>()) {
            bytes = (resultado as JSArrayBuffer).toDart.asUint8List();
          }
          // Las pistas se liberan hasta tener el último bloque del audio.
          _detenerPistas();
          if (_listo != null && !_listo!.isCompleted) {
            _listo!.complete(bytes);
          }
        }).toJS;
        lector.readAsArrayBuffer(blob);
      }).toJS;

      // timeslice corto: los móviles entregan bloques aunque el stop sea
      // inmediato; el onstop siempre agrega el bloque final.
      recorder.start(250);
      _recorder = recorder;
      _iniciarSilencio(stream);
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
    final listo = Completer<Uint8List?>();
    _listo = listo;
    _detenerAnalisis();
    _recorder = null;
    try {
      recorder.stop();
    } catch (_) {
      if (!listo.isCompleted) listo.complete(null);
    }
    final bytes = await listo.future.timeout(
      const Duration(seconds: 8),
      onTimeout: () {
        _detenerPistas();
        return null;
      },
    );
    _detenerPistas();
    return bytes;
  }

  void dispose() {
    _detenerAnalisis();
    final recorder = _recorder;
    _recorder = null;
    try {
      recorder?.stop();
    } catch (_) {
      // Ya estaba detenido.
    }
    _detenerPistas();
  }

  /// Mide el volumen del micrófono y corta tras 2 s de silencio.
  void _iniciarSilencio(web.MediaStream stream) {
    try {
      final contexto = web.AudioContext();
      final fuente = web.MediaStreamAudioSourceNode(
        contexto,
        web.MediaStreamAudioSourceOptions(mediaStream: stream),
      );
      final analizador = web.AnalyserNode(
        contexto,
        web.AnalyserOptions(fftSize: 512),
      );
      fuente.connect(analizador);
      _contexto = contexto;
      _analizador = analizador;
      _hablo = false;
      _silencioDesde = null;
      contexto.resume();
      _monitor = Timer.periodic(
        const Duration(milliseconds: 120),
        (_) => _medirVolumen(),
      );
    } catch (_) {
      // Sin AudioContext la grabación sigue con el botón manual.
    }
  }

  void _medirVolumen() {
    final analizador = _analizador;
    if (analizador == null) {
      return;
    }
    final datos = Uint8List(analizador.fftSize);
    analizador.getByteTimeDomainData(datos.toJS);
    var suma = 0.0;
    for (final valor in datos) {
      final diferencia = (valor - 128) / 128.0;
      suma += diferencia * diferencia;
    }
    final rms = math.sqrt(suma / datos.length);

    if (rms > _umbral) {
      _hablo = true;
      _silencioDesde = null;
      return;
    }
    if (!_hablo) {
      return;
    }
    _silencioDesde ??= DateTime.now();
    if (DateTime.now().difference(_silencioDesde!) >= _silencioParaCortar) {
      _silencioDesde = null;
      _hablo = false;
      onSilence?.call();
    }
  }

  void _detenerAnalisis() {
    _monitor?.cancel();
    _monitor = null;
    _analizador = null;
    try {
      _contexto?.close();
    } catch (_) {
      // El contexto ya estaba cerrado.
    }
    _contexto = null;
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
    _detenerAnalisis();
    _detenerPistas();
    _recorder = null;
  }
}

String get audioMime => 'audio/webm';
String get audioExtension => 'webm';
