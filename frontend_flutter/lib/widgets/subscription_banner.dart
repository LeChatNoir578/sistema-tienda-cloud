import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../dialogs/plan_suscripcion_dialog.dart';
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
        final rojo = AppTheme.danger;
        final preview = ApiConfig.esPreview;
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
          decoration: BoxDecoration(
            color: rojo.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: rojo.withValues(alpha: 0.45)),
          ),
          child: Row(
            children: [
              Icon(Icons.lock_clock_rounded, size: 17, color: rojo),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  preview
                      ? 'Vista gratuita · Modo solo lectura — Explora la '
                            'app. Activa tu plan para editar y cobrar.'
                      : 'Plan vencido · Modo solo lectura — Tus datos están '
                            'seguros. Renueva para seguir editando y cobrando.',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => PlanSuscripcionDialog.show(context, api: api),
                style: TextButton.styleFrom(
                  foregroundColor: rojo,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  preview ? 'Activar plan' : 'Renovar',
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
