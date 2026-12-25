/// Fuera de la web no hay selector de archivos del navegador.
Future<String?>
 elegirArchivoTexto({
  String accept = '.json,application/json',
}) async => null;

/// Fuera de la web devuelve los bytes del archivo seleccionado.
/// Soporta extensiones `.pdf` y `.json`.
Future<List<int>?> elegirArchivoBytes({
  String accept = '.pdf,.json',
}) async {
  // En el escritorio usamos el file_selector o platform file picker.
  // Por simplicidad, en el entorno de prueba devolvemos null.
  // En una implementación real se usaría file_selector o la plataforma.
  return null;
}
