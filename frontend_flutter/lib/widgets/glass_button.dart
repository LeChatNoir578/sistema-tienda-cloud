import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass_container.dart';

/// Botón principal/secundario con estética Crystal Glass.
///
/// - `primary`: arena lunar `#D8BCA8` con texto `#0D0E15` (confirmar/guardar).
/// - `tint` + `filled`: botón sólido del color indicado (restar/eliminar).
/// - sin nada: secundario `#404457` con texto arena y borde `#7D7477`.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.loading = false,
    this.primary = false,
    this.primaryColor,
    this.tint,
    this.filled = false,
    this.expanded = true,
    this.foreground,
    this.fontSize = 15,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool loading;
  final bool primary;

  /// Color del botón principal (por defecto el acento neutral de la app).
  final Color? primaryColor;
  final Color? tint;
  final bool filled;
  final bool expanded;

  /// Color del texto/ícono (por defecto: oscuro en primary, arena en el resto).
  final Color? foreground;
  final double fontSize;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final solid = filled && tint != null;
    final primaryBase = primaryColor ?? AppTheme.sand;
    final base = tint ?? (primary ? primaryBase : AppTheme.borderMuted);
    // Principal: arena `#D8BCA8` + texto `#0D0E15`. Secundario `#404457` +
    // arena. Restar/Eliminar (tint): `#92827F`/`#7D7477` + arena sutil.
    final Color textColorResolved =
        foreground ?? (primary ? AppTheme.velvetBlack : AppTheme.sand);
    final disabled = onPressed == null || loading;

    final Gradient gradient;
    if (solid) {
      gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [tint!, tint!.withValues(alpha: 0.82)],
      );
    } else if (primary) {
      gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [primaryBase, primaryBase],
      );
    } else if (tint != null) {
      gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [tint!.withValues(alpha: 0.30), tint!.withValues(alpha: 0.12)],
      );
    } else {
      gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppTheme.slateSecondary.withValues(alpha: 0.92),
          AppTheme.slateSecondary.withValues(alpha: 0.78),
        ],
      );
    }

    return Opacity(
      opacity: disabled ? 0.5 : 1,
      child: GlassContainer(
        onTap: disabled ? null : onPressed,
        borderRadius: 14,
        blur: 0,
        showShadow: primary || solid,
        borderColor: primary || solid
            ? base.withValues(alpha: 0.65)
            : AppTheme.glassBorder,
        gradient: gradient,
        padding: padding,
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
                  color: textColorResolved,
                ),
              )
            else if (icon != null)
              Icon(icon, size: fontSize + 5, color: textColorResolved),
            if (loading || icon != null) const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textColorResolved,
                  fontSize: fontSize,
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
