import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../theme/app_theme.dart';

/// Badge estático del animal representativo del país.
///
/// Reemplaza la animación ambiental anterior para mantener la fluidez en
/// celulares de 2 GB de RAM (sin [AnimationController], sin [Ticker], sin
/// repaints por frame).
class CountryAmbientAnimation extends StatelessWidget {
  const CountryAmbientAnimation({
    super.key,
    this.country,
    this.opacity = 0.18,
    this.activa = true,
  });

  /// Código ISO del país. Si es `null` usa el país configurado en la tienda.
  final String? country;

  /// Opacidad general del emoji (se limita al rango `0.12`–`0.30`).
  final double opacity;

  /// Se acepta por compatibilidad con llamadas existentes; no tiene efecto
  /// porque el widget es 100% estático.
  final bool activa;

  @override
  Widget build(BuildContext context) {
    final config = CountryConfig.byCode(widgetCountry());
    final opacidad = opacity.clamp(0.12, 0.30).toDouble();
    final acento = config.accentColor ?? AppTheme.countryAccent;
    return IgnorePointer(
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 14),
          child: Opacity(
            opacity: opacidad,
            child: Text(
              config.animalEmoji,
              style: TextStyle(
                fontSize: 34,
                height: 1,
                shadows: [
                  Shadow(
                    color: acento.withValues(alpha: 0.35),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String widgetCountry() => country ?? AppSettings.country;
}
