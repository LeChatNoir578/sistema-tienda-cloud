import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../dialogs/subscription_modal.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Franja de solo lectura cuando el plan venció. Nunca borra ni cierra datos.
class SubscriptionBanner extends StatelessWidget {
  const SubscriptionBanner({super.key, this.api});

  final ApiService? api;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ApiConfig.modeRevision,
      builder: (context, _, _) {
        if (!ApiConfig.esSoloLectura) return const SizedBox.shrink();
        final preview = ApiConfig.esPreview;
        final color = preview ? AppTheme.sand : AppTheme.danger;
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.45)),
          ),
          child: Row(
            children: [
              Icon(
                preview ? Icons.explore_outlined : Icons.lock_clock_rounded,
                size: 17,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  preview
                      ? 'Modo exploración · Activa tu plan para empezar a '
                            'registrar y cobrar.'
                      : 'Plan vencido · Solo lectura. Tus datos están '
                            'seguros.',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => SubscriptionModal.show(context, api: api),
                style: TextButton.styleFrom(
                  foregroundColor: color,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  preview ? 'Ver planes' : 'Renovar',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
