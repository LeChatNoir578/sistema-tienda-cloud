import 'package:flutter/material.dart';

import '../config/country_config.dart';
import '../theme/app_theme.dart';

/// Etiqueta informativa con la moneda derivada automáticamente del país.
///
/// No permite editar la moneda: al elegir un país, el símbolo y el vocabulario
/// se actualizan juntos desde [CountryConfig].
class CountryAutoCurrencyNote extends StatelessWidget {
  const CountryAutoCurrencyNote({super.key, required this.config});

  final CountryConfig config;

  @override
  Widget build(BuildContext context) {
    final acento = config.accentColor ?? AppTheme.sand;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: acento.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: acento.withValues(alpha: 0.34)),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_outline_rounded, size: 15, color: acento),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              config.monedaAutomatica,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.ivory,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Vista previa del acento, vocabulario local y micro-animación del país.
///
/// Se muestra debajo del selector de país para confirmar en vivo cómo se verá
/// la tienda sin necesidad de elegir moneda por separado.
class CountryPreviewBanner extends StatelessWidget {
  const CountryPreviewBanner({super.key, required this.config});

  final CountryConfig config;

  @override
  Widget build(BuildContext context) {
    final acento = config.accentColor ?? AppTheme.sand;
    return Container(
      height: 54,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xCC10262A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: acento.withValues(alpha: 0.42)),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Text(
                    config.animalEmoji,
                    style: const TextStyle(fontSize: 20, height: 1),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${config.name} · ${config.labels.store} / ${config.labels.food}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    config.animalName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: acento,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
