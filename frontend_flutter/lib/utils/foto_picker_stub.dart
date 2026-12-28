import 'dart:convert';

import 'package:image_picker/image_picker.dart';

/// Cámara/galería nativa (móvil/escritorio) con foto comprimida.
///
/// Devuelve un data URL JPEG listo para guardarse en `photo_base64`.
Future<String?> elegirFotoComprimida({
  bool usarCamara = false,
  int maxLado = 600,
  double calidad = 0.65,
}) async {
  final picker = ImagePicker();
  final archivo = await picker.pickImage(
    source: usarCamara ? ImageSource.camera : ImageSource.gallery,
    maxWidth: maxLado.toDouble(),
    maxHeight: maxLado.toDouble(),
    imageQuality: (calidad * 100).round().clamp(10, 100),
    preferredCameraDevice: CameraDevice.rear,
  );
  if (archivo == null) return null;
  final bytes = await archivo.readAsBytes();
  if (bytes.isEmpty) return null;
  final mime = archivo.mimeType ?? 'image/jpeg';
  return 'data:$mime;base64,${base64Encode(bytes)}';
}
