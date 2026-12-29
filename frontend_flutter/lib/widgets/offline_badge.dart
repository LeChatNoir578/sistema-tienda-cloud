import 'package:flutter/material.dart';

import '../services/offline_queue.dart';

/// Indicador discreto del estado de sincronización offline.
///
/// - "Subiendo datos..." mientras hay operaciones en cola por subir.
/// - "Sin conexión · X ventas guardadas en este celular" con lo pendiente.
/// - "Todo sincronizado" cuando no haya nada pendiente.
class OfflineBadge extends StatelessWidget {
  const OfflineBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final queue = OfflineQueue.instance;
    final bool subiendo = queue.sincronizando.value;
    final int pendientes = queue.pendientes.value;
    String texto;
    if (subiendo) {
      texto = 'Subiendo datos...';
    } else if (pendientes > 0) {
      texto = 'Sin conexión · $pendientes ventas guardadas en este celular';
    } else {
      texto = 'Todo sincronizado';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xCC1F3B40),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0x99526A6F)),
      ),
      child: Text(
        texto,
        style: const TextStyle(fontSize: 10.5, color: Color(0xFFA8B7BF)),
      ),
    );
  }
}
