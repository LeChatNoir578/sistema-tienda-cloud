import 'package:flutter/material.dart';

/// Ruta ligera entre pantallas: fade de 100 ms en lugar de la animación
/// completa de Material, para no gastar GPU en teléfonos de gama baja.
Route<T> instantRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    pageBuilder: (_, _, _) => page,
    transitionDuration: const Duration(milliseconds: 100),
    reverseTransitionDuration: const Duration(milliseconds: 80),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}
