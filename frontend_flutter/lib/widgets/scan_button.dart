import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import '../theme/app_theme.dart';
import 'glass_container.dart';

/// Botón táctil Crystal Glass para abrir el escáner de códigos de barras.
///
/// Mantiene una altura mínima de [height] para que sea fácil de pulsar en el
/// celular, con ícono de cámara/código y texto siempre visible.
class ScanButton extends StatelessWidget {
  const ScanButton({
    super.key,
    required this.onPressed,
    this.label = 'Escanear',
    this.compact = false,
    this.height = 56,
  });

  final VoidCallback? onPressed;
  final String label;
  final bool compact;
  final double height;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Escanear código de barras',
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: GlassContainer(
          onTap: onPressed,
          height: height,
          padding: EdgeInsets.symmetric(horizontal: compact ? 13 : 18),
          borderRadius: 14,
          showShadow: false,
          borderColor: AppTheme.accentBlue.withValues(alpha: 0.55),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.accentBlue.withValues(alpha: 0.32),
              AppTheme.accentBlue.withValues(alpha: 0.12),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              GlassIcon(
                icon: Icons.qr_code_scanner_rounded,
                size: compact ? 34 : 38,
                iconSize: compact ? 18 : 20,
                color: AppColors.cautiousBlue,
              ),
              SizedBox(width: compact ? 8 : 10),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 13.5 : 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
