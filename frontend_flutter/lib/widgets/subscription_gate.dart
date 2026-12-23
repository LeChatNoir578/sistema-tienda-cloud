import 'dart:async';

import 'package:flutter/material.dart';

import '../dialogs/subscription_limit_dialog.dart';
import '../dialogs/subscription_modal.dart';
import '../services/subscription_events.dart';

/// Escucha los 402 de suscripción y muestra el diálogo adecuado.
///
/// Vive una sola vez en la raíz de la app; no altera la navegación.
class SubscriptionGate extends StatefulWidget {
  const SubscriptionGate({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<SubscriptionGate> createState() => _SubscriptionGateState();
}

class _SubscriptionGateState extends State<SubscriptionGate> {
  StreamSubscription<SubscriptionEvent>? _suscripcion;
  bool _mostrando = false;

  @override
  void initState() {
    super.initState();
    _suscripcion = SubscriptionEvents.instance.stream.listen(_alRecibir);
  }

  @override
  void dispose() {
    _suscripcion?.cancel();
    super.dispose();
  }

  Future<void> _alRecibir(SubscriptionEvent event) async {
    if (_mostrando) return;
    final context = widget.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _mostrando = true;
    try {
      if (event.kind == SubscriptionEventKind.trialLimit) {
        await TrialLimitDialog.show(context, limit: event.limit);
      } else {
        await SubscriptionModal.show(context);
      }
    } finally {
      _mostrando = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
