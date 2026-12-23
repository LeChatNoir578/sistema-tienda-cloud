import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../dialogs/subscription_modal.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';

/// Franja de aviso: plan por vencer (ámbar) o vencido (solo lectura).
///
/// Nunca borra ni cierra datos y no bloquea la navegación.
class SubscriptionBanner extends StatelessWidget {
  const SubscriptionBanner({super.key, this.api});

  final ApiService? api;

  String get _mensajeVencimiento {
    final dias = ApiConfig.diasParaVencer ?? 0;
    if (dias >= 2) {
      return 'Tu plan vence en $dias días. Renueva ahora para no perder '
          'el acceso.';
    }
    if (dias == 1) {
      return 'Tu plan vence mañana. Renueva para seguir operando sin '
          'interrupciones.';
    }
    return 'Tu plan vence hoy. Renueva para mantener tu cuenta activa.';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ApiConfig.modeRevision,
      builder: (context, _, _) {
        final porVencer = ApiConfig.porVencer;
        if (!ApiConfig.esSoloLectura && !porVencer) {
          return const SizedBox.shrink();
        }
        final preview = ApiConfig.esPreview;
        final color = porVencer
            ? AppTheme.acentoHardware
            : preview
            ? AppTheme.sand
            : AppTheme.danger;
        final icono = porVencer
            ? Icons.schedule_rounded
            : preview
            ? Icons.explore_outlined
            : Icons.lock_clock_rounded;
        final mensaje = porVencer
            ? _mensajeVencimiento
            : preview
            ? 'Modo exploración · Activa tu plan para empezar a '
                  'registrar y cobrar.'
            : 'Plan vencido · Solo lectura. Tus datos están seguros.';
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
              Icon(icono, size: 17, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  mensaje,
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
                  porVencer || !preview ? 'Renovar' : 'Ver planes',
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
