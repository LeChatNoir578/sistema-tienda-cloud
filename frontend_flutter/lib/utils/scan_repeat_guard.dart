/// Ventana en la que se ignora el mismo código mientras sigue frente a la
/// cámara (evita sumar varias veces por frames consecutivos).
const Duration kScanRepeatWindow = Duration(milliseconds: 1200);

/// Tiempo sin ver el código tras el cual se olvida para permitir re-escanearlo.
const Duration kScanAbsenceReset = Duration(seconds: 1);

/// Indica si una detección de cámara debe agregar el producto a la cuenta.
///
/// Un código distinto se acepta de inmediato. El mismo código sólo se acepta
/// cuando el último avistamiento fue hace al menos [kScanRepeatWindow].
bool aceptarCodigoEscaneado({
  required String codigo,
  required String? ultimoCodigo,
  required DateTime? ultimaVezVisto,
  required DateTime ahora,
}) {
  if (codigo != ultimoCodigo) return true;
  final visto = ultimaVezVisto;
  if (visto == null) return true;
  return ahora.difference(visto) >= kScanRepeatWindow;
}

/// Indica si la ausencia del código ya alcanzó [kScanAbsenceReset].
bool debeOlvidarCodigoEscaneado({
  required DateTime? ultimaVezVisto,
  required DateTime ahora,
}) {
  final visto = ultimaVezVisto;
  return visto != null && ahora.difference(visto) >= kScanAbsenceReset;
}
