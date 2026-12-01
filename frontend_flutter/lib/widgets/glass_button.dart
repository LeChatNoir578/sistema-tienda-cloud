import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass_container.dart';

/// Botón principal/secundario con estética Crystal Glass.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.loading = false,
    this.primary = false,
    this.tint,
    this.expanded = true,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool loading;
  final bool primary;
  final Color? tint;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final base = tint ?? (primary ? AppTheme.accent : Colors.white);
    final textColor = primary && tint == null
        ? const Color(0xFF04231C)
        : Colors.white;
    final disabled = onPressed == null || loading;

    final gradient = tint != null
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tint!.withValues(alpha: 0.30),
              tint!.withValues(alpha: 0.12),
            ],
          )
        : primary
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.accent.withValues(alpha: 0.92),
              AppTheme.accentBlue.withValues(alpha: 0.72),
            ],
          )
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.white.withValues(alpha: 0.15),
              Colors.white.withValues(alpha: 0.06),
            ],
          );

    return Opacity(
      opacity: disabled ? 0.55 : 1,
      child: GlassContainer(
        onTap: disabled ? null : onPressed,
        borderRadius: 14,
        showShadow: primary,
        borderColor: base.withValues(alpha: primary ? 0.52 : 0.24),
        gradient: gradient,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        child: Row(
          mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (loading)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: textColor,
                ),
              )
            else if (icon != null)
              Icon(icon, size: 20, color: textColor),
            if (loading || icon != null) const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textColor,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
