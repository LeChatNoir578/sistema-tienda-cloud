import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';

/// Tema visual por pantalla, cargado desde `assets/config/*.json`.
class ScreenTheme {
  const ScreenTheme({
    required this.id,
    required this.assetPath,
    required this.scrimOverlay,
    required this.glassTintColor,
    required this.glassOpacityStart,
    required this.glassOpacityEnd,
    required this.blurSigmaX,
    required this.blurSigmaY,
    required this.borderColor,
    required this.borderWidth,
    required this.textPrimary,
    required this.textSecondary,
    required this.accentButton,
    required this.accentHighlight,
    required this.fallbackColors,
  });

  final String id;
  final String assetPath;
  final Color scrimOverlay;
  final Color glassTintColor;
  final double glassOpacityStart;
  final double glassOpacityEnd;
  final double blurSigmaX;
  final double blurSigmaY;
  final Color borderColor;
  final double borderWidth;
  final Color textPrimary;
  final Color textSecondary;
  final Color accentButton;
  final Color accentHighlight;
  final List<Color> fallbackColors;

  static const ScreenTheme loginFallback = ScreenTheme(
    id: 'emerald_velvet_login',
    assetPath: 'assets/images/fondo_login.jpg',
    scrimOverlay: Color(0x26070A08),
    glassTintColor: AppTheme.glassSurface,
    glassOpacityStart: 0.70,
    glassOpacityEnd: 0.60,
    blurSigmaX: 16.0,
    blurSigmaY: 16.0,
    borderColor: AppTheme.glassBorder,
    borderWidth: 1.2,
    textPrimary: AppTheme.ivory,
    textSecondary: AppTheme.mint,
    accentButton: AppTheme.emerald,
    accentHighlight: AppTheme.emeraldGlow,
    fallbackColors: [
      AppTheme.velvetBlack,
      AppTheme.velvetSurface,
      AppTheme.deepEmerald,
      AppTheme.deepEmeraldBright,
    ],
  );

  static const ScreenTheme dashboardFallback = ScreenTheme(
    id: 'emerald_velvet_dashboard',
    assetPath: 'assets/images/fondo_paisaje.jpg',
    scrimOverlay: Color(0x1F070A08),
    glassTintColor: AppTheme.glassSurface,
    glassOpacityStart: 0.68,
    glassOpacityEnd: 0.62,
    blurSigmaX: 16.0,
    blurSigmaY: 16.0,
    borderColor: AppTheme.glassBorder,
    borderWidth: 1.2,
    textPrimary: AppTheme.ivory,
    textSecondary: AppTheme.mint,
    accentButton: AppTheme.emerald,
    accentHighlight: AppTheme.emeraldGlow,
    fallbackColors: [
      AppTheme.velvetBlack,
      AppTheme.velvetSurface,
      AppTheme.deepEmerald,
      AppTheme.deepEmeraldBright,
    ],
  );

  /// Calibración más oscura y contrastada para leer cifras grandes.
  static const ScreenTheme reportsFallback = ScreenTheme(
    id: 'emerald_velvet_reportes',
    assetPath: 'assets/images/fondo_paisaje.jpg',
    scrimOverlay: Color(0x40070A08),
    glassTintColor: AppTheme.glassSurface,
    glassOpacityStart: 0.74,
    glassOpacityEnd: 0.64,
    blurSigmaX: 16.0,
    blurSigmaY: 16.0,
    borderColor: AppTheme.glassBorder,
    borderWidth: 1.2,
    textPrimary: AppTheme.ivory,
    textSecondary: AppTheme.mint,
    accentButton: AppTheme.emerald,
    accentHighlight: AppTheme.emeraldGlow,
    fallbackColors: [
      AppTheme.velvetBlack,
      AppTheme.velvetSurface,
      AppTheme.deepEmerald,
      AppTheme.deepEmeraldBright,
    ],
  );

  LinearGradient get fallbackGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: fallbackColors,
  );

  static Future<ScreenTheme> load(
    String assetPath, {
    required ScreenTheme fallback,
  }) async {
    try {
      final raw = await rootBundle.loadString(assetPath);
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return fallback;
      return ScreenTheme.fromJson(json, fallback: fallback);
    } catch (_) {
      return fallback;
    }
  }

  factory ScreenTheme.fromJson(
    Map<String, dynamic> json, {
    required ScreenTheme fallback,
  }) {
    final calib = json['glassmorphism_calibration'];
    final map = calib is Map
        ? Map<String, dynamic>.from(calib)
        : const <String, dynamic>{};
    final paletteRaw = json['color_palette'];
    final palette = paletteRaw is Map
        ? Map<String, dynamic>.from(paletteRaw)
        : const <String, dynamic>{};

    final fallbackColors = <Color>[];
    for (final value in palette.values) {
      final color = _parseColor(value);
      if (color != null) fallbackColors.add(color);
    }

    return ScreenTheme(
      id: (json['id'] ?? fallback.id).toString(),
      assetPath: (json['asset_path'] ?? fallback.assetPath).toString(),
      scrimOverlay:
          _parseColor(map['background_scrim_overlay']) ?? fallback.scrimOverlay,
      glassTintColor:
          _parseColor(map['glass_tint_color']) ?? fallback.glassTintColor,
      glassOpacityStart:
          _toDouble(map['glass_opacity_start']) ?? fallback.glassOpacityStart,
      glassOpacityEnd:
          _toDouble(map['glass_opacity_end']) ?? fallback.glassOpacityEnd,
      blurSigmaX: _toDouble(map['blur_sigma_x']) ?? fallback.blurSigmaX,
      blurSigmaY: _toDouble(map['blur_sigma_y']) ?? fallback.blurSigmaY,
      borderColor: _parseColor(map['border_color']) ?? fallback.borderColor,
      borderWidth: _toDouble(map['border_width']) ?? fallback.borderWidth,
      textPrimary: _parseColor(map['text_primary']) ?? fallback.textPrimary,
      textSecondary:
          _parseColor(map['text_secondary']) ?? fallback.textSecondary,
      accentButton: _parseColor(map['accent_button']) ?? fallback.accentButton,
      accentHighlight:
          _parseColor(map['accent_highlight']) ?? fallback.accentHighlight,
      fallbackColors: fallbackColors.length >= 2
          ? fallbackColors
          : fallback.fallbackColors,
    );
  }

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static Color? _parseColor(dynamic value) {
    if (value == null) return null;
    if (value is int) return Color(value);
    var s = value.toString().trim();
    if (s.isEmpty) return null;

    // rgba(r,g,b,a)
    final rgba = RegExp(
      r'^rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*([0-9.]+)\s*\)$',
      caseSensitive: false,
    ).firstMatch(s);
    if (rgba != null) {
      final r = int.tryParse(rgba.group(1)!) ?? 0;
      final g = int.tryParse(rgba.group(2)!) ?? 0;
      final b = int.tryParse(rgba.group(3)!) ?? 0;
      final a = double.tryParse(rgba.group(4)!) ?? 1.0;
      return Color.fromRGBO(
        r.clamp(0, 255),
        g.clamp(0, 255),
        b.clamp(0, 255),
        a.clamp(0.0, 1.0),
      );
    }

    // rgb(r,g,b)
    final rgb = RegExp(
      r'^rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)$',
      caseSensitive: false,
    ).firstMatch(s);
    if (rgb != null) {
      final r = int.tryParse(rgb.group(1)!) ?? 0;
      final g = int.tryParse(rgb.group(2)!) ?? 0;
      final b = int.tryParse(rgb.group(3)!) ?? 0;
      return Color.fromARGB(
        255,
        r.clamp(0, 255),
        g.clamp(0, 255),
        b.clamp(0, 255),
      );
    }

    // #RRGGBB / #AARRGGBB
    if (s.startsWith('#')) s = s.substring(1);
    if (s.startsWith('0x') || s.startsWith('0X')) s = s.substring(2);
    if (s.length == 6) s = 'FF$s';
    if (s.length != 8) return null;
    final intVal = int.tryParse(s, radix: 16);
    if (intVal == null) return null;
    return Color(intVal);
  }
}

/// InheritedWidget que expone el [ScreenTheme] activo a los widgets glass.
class GlassThemeScope extends InheritedWidget {
  const GlassThemeScope({super.key, required this.theme, required super.child});

  final ScreenTheme theme;

  static ScreenTheme of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<GlassThemeScope>();
    return scope?.theme ?? ScreenTheme.dashboardFallback;
  }

  static ScreenTheme? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<GlassThemeScope>()?.theme;
  }

  @override
  bool updateShouldNotify(GlassThemeScope oldWidget) =>
      theme != oldWidget.theme;
}
