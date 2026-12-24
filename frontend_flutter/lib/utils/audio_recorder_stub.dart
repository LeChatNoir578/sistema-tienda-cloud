import 'dart:typed_data';

/// Fuera de la web no hay grabación de audio.
class AudioRecorder {
  /// Se llama al detectar ~2 s de silencio tras haber hablado.
  void Function()? onSilence;

  bool get grabando => false;

  Future<bool> start() async => false;

  Future<Uint8List?> stop() async => null;

  String get mimeGrabado => audioMime;

  String get extensionGrabado => audioExtension;

  void dispose() {}
}

String get audioMime => 'audio/webm';
String get audioExtension => 'webm';
