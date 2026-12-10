import 'package:flutter/material.dart';

/// Paleta **Lunar Stillness** del Sistema de Tienda Cloud + crystal glass.
///
/// Los nombres históricos se conservan para no romper widgets, pero ahora
/// apuntan a la paleta nocturna / arena lunar de alto contraste.
class AppTheme {
  AppTheme._();

  // Fondo atmosférico.
  static const Color velvetBlack = Color(0xFF0D0E15); // negro azulado profundo
  static const Color velvetSurface = Color(0xFF262C3E); // azul pizarra oscuro
  static const Color deepEmerald = Color(0xFF0D0E15);
  static const Color deepEmeraldBright = Color(0xFF262C3E);

  // Superficies Crystal Glass.
  static const Color glassSurface = Color(0xFF262C3E); // #262C3E
  static const double glassOpacity = 0.60; // 55–65%
  static const Color glassBorder = Color(0x595B5A66); // #5B5A66 al 35%

  // Acentos Lunar Stillness.
  static const Color sand = Color(0xFFD8BCA8); // arena lunar cálido
  static const Color sandLight = Color(0xFFF2ECE4); // blanco marfil suave
  static const Color slateSecondary = Color(0xFF404457); // secundario
  static const Color borderMuted = Color(0xFF7D7477); // borde
  static const Color silverMuted = Color(
    0xFF92827F,
  ); // restar/quitar + detalles
  static const Color roseMuted = Color(0xFFAE968D); // subtítulos/etiquetas

  // Nombres usados por el resto de la app (remap a Lunar Stillness).
  static const Color emerald = sand;
  static const Color emeraldGlow = sand;
  static const Color accent = sand;
  static const Color accentBlue = sand;
  static const Color ivory = sandLight;
  static const Color mint = roseMuted;
  static const Color amber = sand;
  static const Color terracotta = silverMuted;
  static const Color terracottaLight = roseMuted;
  static const Color warning = sand;
  static const Color success = sand;
  static const Color danger = Color(0xFFE38A78); // error legible sobre oscuro
  static const Color deepSurface = glassSurface;

  /// Degradado diagonal principal: negro azulado → azul pizarra.
  static const LinearGradient atmosphereGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [velvetBlack, velvetSurface],
  );

  /// Resplandor radial lunar arriba a la izquierda.
  static final RadialGradient glowTopLeft = RadialGradient(
    center: const Alignment(-0.9, -0.95),
    radius: 1.2,
    colors: [
      slateSecondary.withValues(alpha: 0.55),
      slateSecondary.withValues(alpha: 0.18),
      Colors.transparent,
    ],
    stops: const [0.0, 0.45, 1.0],
  );

  /// Resplandor radial arena abajo a la derecha.
  static final RadialGradient glowBottomRight = RadialGradient(
    center: const Alignment(0.95, 1.0),
    radius: 1.25,
    colors: [
      sand.withValues(alpha: 0.10),
      slateSecondary.withValues(alpha: 0.14),
      Colors.transparent,
    ],
    stops: const [0.0, 0.5, 1.0],
  );

  /// Viñeta oscura para descansar la vista y dar profundidad.
  static const LinearGradient vignette = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0x33000000), Color(0x80000000)],
    stops: [0.0, 0.6, 1.0],
  );

  /// Color semántico según existencias.
  static Color stockColor(int cantidad) {
    if (cantidad <= 0) {
      return danger;
    }
    if (cantidad <= 5) {
      return warning;
    }
    return success;
  }

  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: sand,
          brightness: Brightness.dark,
        ).copyWith(
          primary: sand,
          secondary: sand,
          surface: glassSurface,
          error: danger,
          onPrimary: velvetBlack,
          onSecondary: velvetBlack,
          onSurface: sandLight,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: sandLight, displayColor: sand),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: sand),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: sand,
        selectionColor: sand.withValues(alpha: 0.32),
        selectionHandleColor: sand,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xF2262C3E),
        contentTextStyle: const TextStyle(color: sandLight, fontSize: 14.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: glassBorder),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xF2262C3E),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: glassBorder),
        ),
        textStyle: const TextStyle(color: sandLight, fontSize: 12.5),
      ),
    );
  }
}
