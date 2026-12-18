import 'package:flutter/material.dart';

/// Paleta **Dark Luxury** del Sistema de Tienda Cloud + crystal glass.
///
/// Los nombres históricos se conservan para no romper widgets, pero ahora
/// apuntan al negro mate / carbón / dorado bronce de alto contraste.
class AppTheme {
  AppTheme._();

  // Fondo y superficies globales.
  static const Color velvetBlack = Color(0xFF0D0D0D); // negro profundo mate
  static const Color velvetSurface = Color(0xFF1C1C1E); // gris carbón oscuro
  static const Color deepEmerald = Color(0xFF0D0D0D);
  static const Color deepEmeraldBright = Color(0xFF1C1C1E);

  // Crystal Glass.
  static const Color glassSurface = Color(0xFF1C1C1E);
  static const double glassOpacity = 0.60;
  static const Color glassBorder = Color(0x33B08D57); // #B08D57 al 20%

  // Acentos Dark Luxury.
  static const Color sand = Color(0xFFB08D57); // dorado bronce
  static const Color sandLight = Color(0xFFEAEAEA); // blanco suave
  static const Color slateSecondary = Color(0xFF2A2A2D);
  static const Color borderMuted = Color(0xFFB08D57);
  static const Color silverMuted = Color(0xFFB08D57);
  static const Color roseMuted = Color(0xFFEAEAEA);

  // Zona Deudores / Importes / Encargos.
  static const Color debtorSurface = Color(0xFF09221F); // esmeralda nocturno
  static const Color debtorText = Color(0xFFD0E2E5); // azul hielo / plata

  // Nombres usados por el resto de la app.
  static const Color emerald = sand;
  static const Color emeraldGlow = sand;
  static const Color accent = sand;
  static const Color accentBlue = sand;
  static const Color ivory = sandLight;
  static const Color mint = sand;
  static const Color amber = sand;
  static const Color terracotta = sand;
  static const Color terracottaLight = Color(0xFFE38A78);
  static const Color warning = sand;
  static const Color success = sand;
  static const Color danger = Color(0xFFE38A78); // sólo errores/destructivo
  static const Color deepSurface = glassSurface;

  /// Degradado diagonal principal: negro mate → carbón.
  static const LinearGradient atmosphereGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [velvetBlack, velvetSurface],
  );

  /// Resplandor radial dorado arriba a la izquierda.
  static final RadialGradient glowTopLeft = RadialGradient(
    center: const Alignment(-0.9, -0.95),
    radius: 1.2,
    colors: [
      sand.withValues(alpha: 0.10),
      sand.withValues(alpha: 0.04),
      Colors.transparent,
    ],
    stops: const [0.0, 0.45, 1.0],
  );

  /// Resplandor radial dorado abajo a la derecha.
  static final RadialGradient glowBottomRight = RadialGradient(
    center: const Alignment(0.95, 1.0),
    radius: 1.25,
    colors: [
      sand.withValues(alpha: 0.07),
      sand.withValues(alpha: 0.03),
      Colors.transparent,
    ],
    stops: const [0.0, 0.5, 1.0],
  );

  /// Viñeta oscura para dar profundidad.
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
          secondary: sandLight,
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
        backgroundColor: const Color(0xF21C1C1E),
        contentTextStyle: const TextStyle(color: sandLight, fontSize: 14.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: glassBorder),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xF21C1C1E),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: glassBorder),
        ),
        textStyle: const TextStyle(color: sandLight, fontSize: 12.5),
      ),
    );
  }
}
