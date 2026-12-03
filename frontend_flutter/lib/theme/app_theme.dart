import 'package:flutter/material.dart';

/// Paleta Emerald Green & Velvet Black del Sistema de Tienda Cloud.
///
/// Los nombres históricos (`accent`, `danger`, `warning`, `success`) se
/// conservan para no romper los widgets existentes, pero ahora apuntan a la
/// paleta esmeralda/terracota de alto contraste.
class AppTheme {
  AppTheme._();

  // Fondo atmosférico.
  static const Color velvetBlack = Color(0xFF070A08);
  static const Color velvetSurface = Color(0xFF0D110F);
  static const Color deepEmerald = Color(0xFF0A2E1D);
  static const Color deepEmeraldBright = Color(0xFF0F4C2E);

  // Superficies Crystal Glass.
  static const Color glassSurface = Color(0xFF111915);
  static const double glassOpacity = 0.65;
  static const Color glassBorder = Color(0x382BB673); // #2BB673 al 22%

  // Acentos y jerarquía.
  static const Color emerald = Color(0xFF107C41);
  static const Color emeraldGlow = Color(0xFF2BB673);
  static const Color ivory = Color(0xFFF4F1EA);
  static const Color mint = Color(0xFF8FD6B3);
  static const Color amber = Color(0xFFD4A359);
  static const Color terracotta = Color(0xFFB84A39);
  static const Color terracottaLight = Color(0xFFE38A78);

  // Nombres usados por el resto de la app.
  static const Color accent = emeraldGlow;
  static const Color accentBlue = mint;
  static const Color danger = terracottaLight;
  static const Color warning = amber;
  static const Color success = emeraldGlow;
  static const Color deepSurface = glassSurface;

  /// Degradado diagonal principal: Velvet Black → Deep Emerald.
  static const LinearGradient atmosphereGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [velvetBlack, velvetSurface, deepEmerald, deepEmeraldBright],
    stops: [0.0, 0.36, 0.78, 1.0],
  );

  /// Resplandor radial esmeralda arriba a la izquierda.
  static final RadialGradient glowTopLeft = RadialGradient(
    center: const Alignment(-0.9, -0.95),
    radius: 1.2,
    colors: [
      deepEmeraldBright.withValues(alpha: 0.90),
      deepEmerald.withValues(alpha: 0.40),
      Colors.transparent,
    ],
    stops: const [0.0, 0.45, 1.0],
  );

  /// Resplandor radial esmeralda abajo a la derecha.
  static final RadialGradient glowBottomRight = RadialGradient(
    center: const Alignment(0.95, 1.0),
    radius: 1.25,
    colors: [
      emerald.withValues(alpha: 0.46),
      deepEmerald.withValues(alpha: 0.22),
      Colors.transparent,
    ],
    stops: const [0.0, 0.5, 1.0],
  );

  /// Viñeta oscura para descansar la vista y dar profundidad.
  static const LinearGradient vignette = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0x33000000), Color(0x8C000000)],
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
          seedColor: emerald,
          brightness: Brightness.dark,
        ).copyWith(
          primary: emerald,
          secondary: emeraldGlow,
          surface: glassSurface,
          error: danger,
          onPrimary: Colors.white,
          onSecondary: velvetBlack,
          onSurface: ivory,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: ivory, displayColor: ivory),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: emeraldGlow,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: emeraldGlow,
        selectionColor: emeraldGlow.withValues(alpha: 0.32),
        selectionHandleColor: emeraldGlow,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xF2111915),
        contentTextStyle: const TextStyle(color: ivory, fontSize: 14.5),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: glassBorder),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xF2111915),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: glassBorder),
        ),
        textStyle: const TextStyle(color: ivory, fontSize: 12.5),
      ),
    );
  }
}
