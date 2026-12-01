import 'package:flutter/material.dart';

/// Paleta y tema oscuro del Sistema de Tienda Cloud.
class AppTheme {
  AppTheme._();

  static const Color accent = Color(0xFF5FE3C0);
  static const Color accentBlue = Color(0xFF58A6FF);
  static const Color danger = Color(0xFFFF7A7A);
  static const Color warning = Color(0xFFFFC46B);
  static const Color success = Color(0xFF6BE89B);
  static const Color deepSurface = Color(0xFF0A1A24);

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
          seedColor: accent,
          brightness: Brightness.dark,
        ).copyWith(
          primary: accent,
          secondary: accentBlue,
          surface: deepSurface,
          error: danger,
          onPrimary: const Color(0xFF04231C),
          onSurface: Colors.white,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: Colors.transparent,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(color: accent),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: 0.30),
        selectionHandleColor: accent,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xF20C2029),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xF20C2029),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}
