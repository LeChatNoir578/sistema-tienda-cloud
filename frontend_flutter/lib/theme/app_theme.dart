import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import 'app_colors.dart';

/// Tema global del Sistema de Tienda Cloud.
///
/// Los nombres históricos se conservan para no romper widgets, pero todos
/// apuntan a la paleta **Black Chasm & Cautious Blue** de [AppColors].
class AppTheme {
  AppTheme._();

  // Fondo y superficies.
  static const Color velvetBlack = AppColors.blackChasm;
  static const Color velvetSurface = AppColors.pallasite;
  static const Color deepEmerald = AppColors.blackChasm;
  static const Color deepEmeraldBright = AppColors.pallasite;

  static const Color glassSurface = AppColors.pallasite;
  static const double glassOpacity = 0.90;
  static const Color glassBorder = AppColors.jablon;

  // Acentos.
  static Color get sand => countryAccent;
  static Color get sandLight => countryAccent;
  static const Color slateSecondary = AppColors.pallasiteLight;
  static const Color borderMuted = AppColors.jablon;
  static const Color silverMuted = AppColors.calmingSpace;
  static const Color roseMuted = AppColors.calmingSpace;

  // Zona Fiado / Importes / Encargos.
  static const Color debtorSurface = AppColors.pallasiteLight;
  static const Color debtorText = AppColors.cautiousBlue;

  // Alias usados por el resto de la app.
  static Color get emerald => countryAccent;
  static Color get emeraldGlow => countryAccent;
  static Color get accent => countryAccent;
  static Color get accentBlue => countryAccent;
  static const Color ivory = AppColors.cautiousBlue;
  static const Color mint = AppColors.calmingSpace;
  static const Color amber = AppColors.weatheredPebble;
  static const Color terracotta = AppColors.pallasiteLight;
  static const Color terracottaLight = AppColors.danger;
  static const Color warning = AppColors.weatheredPebble;
  static const Color success = AppColors.cautiousBlue;
  static const Color danger = AppColors.danger;
  static const Color deepSurface = AppColors.pallasite;

  // -------------------------------------------------------------------
  // Esquema 80/20: acento de identidad por módulo (el 80% es la base).
  // -------------------------------------------------------------------
  static const Color acentoRetail = Color(0xFFD6DEE5);
  static const Color acentoFood = Color(0xFFC88A5B);
  static const Color acentoLivestock = Color(0xFF6B8E6E);
  static const Color acentoHardware = Color(0xFFC5A059);

  /// Acento del módulo (solo navegación e identidad).
  static Color accentForMode(String businessMode) => switch (businessMode) {
    'food' => acentoFood,
    'livestock' => acentoLivestock,
    'hardware' => acentoHardware,
    // En tienda/abarrotes el acento de identidad es el del país.
    _ => countryAccent,
  };

  /// Color de texto/ícono sobre el acento del módulo.
  static Color onAccentForMode(String businessMode) => switch (businessMode) {
    'livestock' => const Color(0xFFFFFFFF),
    _ => AppColors.onLight,
  };

  /// Acento sutil del país configurado en la tienda.
  ///
  /// México conserva el acento neutral actual; los demás países aplican un
  /// matiz ligero sobre la misma base oscura crystal-glass.
  static Color get countryAccent =>
      AppSettings.countryConfig.accentColor ?? AppColors.cautiousBlue;

  /// Acento del modo activo ahora mismo (incluye la vista previa).
  static Color get accentActual =>
      accentForMode(ApiConfig.effectiveBusinessMode);
  static Color get onAccentActual =>
      onAccentForMode(ApiConfig.effectiveBusinessMode);

  /// Degradado diagonal principal: Black Chasm → Pallasite.
  static const LinearGradient atmosphereGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.blackChasm, AppColors.pallasite],
  );

  /// Resplandor radial arriba a la izquierda.
  static final RadialGradient glowTopLeft = RadialGradient(
    center: const Alignment(-0.9, -0.95),
    radius: 1.2,
    colors: [
      AppColors.cautiousBlue.withValues(alpha: 0.07),
      AppColors.pallasiteLight.withValues(alpha: 0.18),
      Colors.transparent,
    ],
    stops: const [0.0, 0.45, 1.0],
  );

  /// Resplandor radial abajo a la derecha.
  static final RadialGradient glowBottomRight = RadialGradient(
    center: const Alignment(0.95, 1.0),
    radius: 1.25,
    colors: [
      AppColors.jablon.withValues(alpha: 0.28),
      AppColors.pallasite.withValues(alpha: 0.20),
      Colors.transparent,
    ],
    stops: const [0.0, 0.5, 1.0],
  );

  /// Viñeta oscura para profundidad.
  static const LinearGradient vignette = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x00000000), Color(0x2E000000), Color(0x73000000)],
    stops: [0.0, 0.6, 1.0],
  );

  /// Color semántico según existencias (informativo).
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
          seedColor: AppColors.cautiousBlue,
          brightness: Brightness.dark,
        ).copyWith(
          primary: AppColors.cautiousBlue,
          secondary: AppColors.calmingSpace,
          surface: AppColors.pallasite,
          error: AppColors.danger,
          onPrimary: AppColors.onLight,
          onSecondary: AppColors.onLight,
          onSurface: AppColors.cautiousBlue,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: AppColors.cautiousBlue,
        displayColor: AppColors.cautiousBlue,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.cautiousBlue,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppColors.cautiousBlue,
        selectionColor: AppColors.cautiousBlue.withValues(alpha: 0.30),
        selectionHandleColor: AppColors.cautiousBlue,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xF21C3D42),
        contentTextStyle: const TextStyle(
          color: AppColors.cautiousBlue,
          fontSize: 14.5,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.jablon),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xF21C3D42),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.jablon),
        ),
        textStyle: const TextStyle(
          color: AppColors.cautiousBlue,
          fontSize: 12.5,
        ),
      ),
      dialogTheme: const DialogThemeData(backgroundColor: AppColors.pallasite),
      popupMenuTheme: const PopupMenuThemeData(color: AppColors.pallasite),
    );
  }
}
