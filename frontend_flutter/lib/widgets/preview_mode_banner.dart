import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../theme/app_theme.dart';

/// Franja discreta cuando se prueban pantallas de otro giro.
///
/// No persiste nada: "Volver a mi negocio" lo resuelve la pantalla que la usa.
class PreviewModeBanner extends StatelessWidget {
  const PreviewModeBanner({super.key, required this.onVolver});

  final VoidCallback onVolver;

  @override
  Widget build(BuildContext context) {
    final preview = ApiConfig.previewBusinessMode;
    if (preview == null) return const SizedBox.shrink();
    final acento = AppTheme.accentForMode(preview);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: acento.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: acento.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: [
          Icon(Icons.visibility_outlined, size: 16, color: acento),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              'Vista previa: ${ApiConfig.previewModeLabel} ·',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.ivory,
              ),
            ),
          ),
          TextButton(
            onPressed: onVolver,
            style: TextButton.styleFrom(
              foregroundColor: acento,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Volver a mi negocio',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}
