import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import 'subscription_modal.dart';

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
    SubscriptionModal.show(navigator.context);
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
