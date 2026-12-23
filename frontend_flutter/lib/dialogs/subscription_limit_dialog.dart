import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import 'plan_suscripcion_dialog.dart';

/// Aviso al llegar al límite de registros de la prueba gratuita.
class TrialLimitDialog extends StatelessWidget {
  const TrialLimitDialog({super.key, this.limit = 10});

  final int limit;

  static Future<void> show(BuildContext context, {int limit = 10}) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => TrialLimitDialog(limit: limit),
    );
  }

  void _abrirPlan(BuildContext context) {
    final navigator = Navigator.of(context);
    navigator.pop();
    PlanSuscripcionDialog.show(navigator.context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      icon: Icon(
        Icons.inventory_2_outlined,
        color: AppTheme.accentActual,
        size: 30,
      ),
      title: Text(
        '¡Límite de prueba alcanzado ($limit/$limit)!',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      content: Text(
        'Tus $limit registros están seguros. Activa el plan mensual para '
        'agregar registros ilimitados y seguir creciendo.',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: AppTheme.mint),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        GlassButton(
          label: 'Activar Plan Mensual',
          icon: Icons.workspace_premium_rounded,
          filled: true,
          tint: AppTheme.accentActual,
          foreground: AppTheme.onAccentActual,
          expanded: false,
          fontSize: 14,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          onPressed: () => _abrirPlan(context),
        ),
      ],
    );
  }
}

/// Aviso de plan vencido: todo sigue visible, sólo se bloquea escribir.
class SubscriptionExpiredDialog extends StatelessWidget {
  const SubscriptionExpiredDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => const SubscriptionExpiredDialog(),
    );
  }

  void _abrirPlan(BuildContext context) {
    final navigator = Navigator.of(context);
    navigator.pop();
    PlanSuscripcionDialog.show(navigator.context);
  }

  @override
  Widget build(BuildContext context) {
    final preview = ApiConfig.esPreview;
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      icon: Icon(
        Icons.lock_clock_rounded,
        color: preview ? AppTheme.sand : AppTheme.danger,
        size: 30,
      ),
      title: Text(
        preview ? 'Vista gratuita · Solo lectura' : 'Plan vencido',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      content: Text(
        preview
            ? 'Explora toda la app sin costo. Activa tu plan para editar, '
                  'cobrar y usar la IA.'
            : 'Tus datos están seguros. Renueva para seguir editando y cobrando.',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: AppTheme.mint),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Seguir viendo'),
        ),
        TextButton(
          onPressed: () => _abrirPlan(context),
          child: Text(preview ? 'Activar plan' : 'Renovar'),
        ),
      ],
    );
  }
}
