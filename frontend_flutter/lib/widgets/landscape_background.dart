import 'package:flutter/material.dart';

import '../config/screen_theme.dart';

/// Fondo de pantalla con imagen, scrim de contraste y fallback degradado.
///
/// La ruta de la imagen, el color del scrim y el degradado de respaldo provienen
/// del [ScreenTheme] cargado desde `assets/config/*.json`.
class LandscapeBackground extends StatelessWidget {
  const LandscapeBackground({
    super.key,
    required this.child,
    required this.assetPath,
    this.scrimOverlay = const Color(0x520A1624),
    this.fallbackGradient,
    this.safeArea = false,
  });

  final Widget child;
  final String assetPath;
  final Color scrimOverlay;
  final Gradient? fallbackGradient;
  final bool safeArea;

  Gradient get _gradient =>
      fallbackGradient ?? ScreenTheme.dashboardFallback.fallbackGradient;

  @override
  Widget build(BuildContext context) {
    final content = safeArea ? SafeArea(child: child) : child;

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(decoration: BoxDecoration(gradient: _gradient)),
        Image.asset(
          assetPath,
          key: ValueKey(assetPath),
          fit: BoxFit.cover,
          alignment: Alignment.center,
          filterQuality: FilterQuality.medium,
          errorBuilder: (context, error, stackTrace) =>
              DecoratedBox(decoration: BoxDecoration(gradient: _gradient)),
        ),
        // Viñeta suave para dar profundidad al fondo.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.08),
                Colors.black.withValues(alpha: 0.18),
                Colors.black.withValues(alpha: 0.42),
              ],
              stops: const [0.0, 0.55, 1.0],
            ),
          ),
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
    this.textColor = Colors.white,
    this.fontSize = 11.5,
  });

  final String label;
  final IconData? icon;
  final Color? color;
  final Color textColor;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: tint.withValues(alpha: 0.26)),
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
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}
