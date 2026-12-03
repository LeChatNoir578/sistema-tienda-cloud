import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../theme/app_theme.dart';

/// Fondo atmosférico Emerald Green & Velvet Black.
///
/// Combina un degradado diagonal profundo (Velvet Black → Deep Emerald) con
/// dos resplandores radiales esmeralda y una viñeta oscura. El scrim y el
/// degradado de respaldo provienen del [ScreenTheme] de cada pantalla.
class LandscapeBackground extends StatelessWidget {
  const LandscapeBackground({
    super.key,
    required this.child,
    this.assetPath = '',
    this.scrimOverlay = const Color(0x1F070A08),
    this.fallbackGradient,
    this.safeArea = false,
  });

  final Widget child;

  /// Se conserva por compatibilidad con los temas; el ambiente ya no usa foto.
  final String assetPath;
  final Color scrimOverlay;
  final Gradient? fallbackGradient;
  final bool safeArea;

  @override
  Widget build(BuildContext context) {
    final content = safeArea ? SafeArea(child: child) : child;

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: fallbackGradient ?? AppTheme.atmosphereGradient,
          ),
        ),
        DecoratedBox(decoration: BoxDecoration(gradient: AppTheme.glowTopLeft)),
        DecoratedBox(
          decoration: BoxDecoration(gradient: AppTheme.glowBottomRight),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(gradient: AppTheme.vignette),
        ),
        // Capa oscura configurada por pantalla (background_scrim_overlay).
        ColoredBox(color: scrimOverlay),
        content,
      ],
    );
  }
}

/// Chip de texto en cristal, usado para categorías, stock y etiquetas.
class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    this.icon,
    this.color,
    this.textColor = AppTheme.ivory,
    this.fontSize = 11.5,
    this.filled = false,
  });

  final String label;
  final IconData? icon;
  final Color? color;
  final Color textColor;
  final double fontSize;

  /// Fondo sólido del color indicado (para etiquetas de alerta).
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? AppTheme.mint;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: filled
            ? tint.withValues(alpha: 0.92)
            : tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: filled
              ? tint.withValues(alpha: 0.95)
              : tint.withValues(alpha: 0.30),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 2, color: textColor),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}
