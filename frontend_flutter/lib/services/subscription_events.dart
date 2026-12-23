import 'dart:async';

enum SubscriptionEventKind { trialLimit, expired }

/// Evento global cuando el backend responde 402 por suscripción.
class SubscriptionEvent {
  const SubscriptionEvent(this.kind, {this.limit = 10});

  final SubscriptionEventKind kind;
  final int limit;
}

/// Puente entre ApiService y el diálogo global (sin acoplar UI y red).
class SubscriptionEvents {
  SubscriptionEvents._();

  static final SubscriptionEvents instance = SubscriptionEvents._();

  final StreamController<SubscriptionEvent> _controller =
      StreamController<SubscriptionEvent>.broadcast();

  Stream<SubscriptionEvent> get stream => _controller.stream;

  void emitir(SubscriptionEvent event) {
    _controller.add(event);
  }
}
