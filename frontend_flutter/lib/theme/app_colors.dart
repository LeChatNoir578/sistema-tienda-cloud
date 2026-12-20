import 'package:flutter/material.dart';

/// Paleta **"Black Chasm & Cautious Blue"** del Sistema de Tienda Cloud.
///
/// Única fuente de verdad de colores: ninguna pantalla debe usar hex sueltos
/// de paletas anteriores.
class AppColors {
  AppColors._();

  // Fondo y superficies.
  static const Color blackChasm = Color(0xFF132E32); // fondo principal
  static const Color pallasite = Color(0xFF1C3D42); // contenedores/barras
  static const Color pallasiteLight = Color(0xFF334B51); // tarjetas/modales
  static const Color cardRepeated = Color(0xFF1F3B40); // tarjetas repetidas

  // Bordes y divisores.
  static const Color jablon = Color(0xFF526A6F);
  static const Color weatheredPebble = Color(0xFF788D93);

  // Texto y acentos.
  static const Color cautiousBlue = Color(0xFFD6DEE5); // principal
  static const Color calmingSpace = Color(0xFFA8B7BF); // secundario
  static const Color onLight = Color(0xFF132E32); // texto sobre botón claro

  // Errores / destructivo (legible sobre teal, no pertenece a la paleta previa).
  static const Color danger = Color(0xFFD98E7E);

  /// Superficie de tarjeta con la ligera translucidez de la app.
  static const Color cardSurface = Color(0xCC334B51);
  static const Color cardSurfaceAlt = Color(0xB31F3B40);
}
