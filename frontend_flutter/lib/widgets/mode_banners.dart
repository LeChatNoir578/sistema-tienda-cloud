import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../services/api_service.dart';
import 'preview_mode_banner.dart';
import 'subscription_banner.dart';

/// Agrupa las franjas superiores de vista previa y plan vencido.
///
/// Se reconstruye con [ApiConfig.modeRevision] y no ocupa espacio cuando no
/// hay nada que avisar.
class ModeBanners extends StatelessWidget {
  const ModeBanners({
    super.key,
    required this.onVolver,
    this.api,
    this.conPadding = false,
  });

  final VoidCallback onVolver;
  final ApiService? api;

  /// En el dashboard las franjas viven fuera del padding de la pantalla.
  final bool conPadding;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ApiConfig.modeRevision,
      builder: (context, _, _) {
        final preview = ApiConfig.previewBusinessMode != null;
        final vencido = ApiConfig.esSoloLectura;
        if (!preview && !vencido) return const SizedBox.shrink();
        return Padding(
          padding: conPadding
              ? const EdgeInsets.fromLTRB(14, 14, 14, 0)
              : EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (preview) PreviewModeBanner(onVolver: onVolver),
              if (vencido) SubscriptionBanner(api: api),
            ],
          ),
        );
      },
    );
  }
}
