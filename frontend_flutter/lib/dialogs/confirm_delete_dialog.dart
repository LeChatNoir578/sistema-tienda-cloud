import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Diálogo de confirmación reutilizable para eliminar registros.
///
/// Devuelve `true` si el usuario confirma y `false`/`null` si cancela.
class ConfirmDeleteDialog extends StatelessWidget {
  const ConfirmDeleteDialog({
    super.key,
    required this.title,
    this.message,
    this.confirmLabel = 'Eliminar',
    this.icon = Icons.delete_outline_rounded,
  });

  final String title;
  final String? message;
  final String confirmLabel;
  final IconData icon;

  static Future<bool> show(
    BuildContext context, {
    required String title,
    String? message,
    String confirmLabel = 'Eliminar',
    IconData icon = Icons.delete_outline_rounded,
  }) async {
    final theme = GlassThemeScope.maybeOf(context) ?? ScreenTheme.dashboardFallback;
    final confirmado = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.64),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: ConfirmDeleteDialog(
          title: title,
          message: message,
          confirmLabel: confirmLabel,
          icon: icon,
        ),
      ),
    );
    return confirmado ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassContainer(
          padding: const EdgeInsets.all(22),
          borderRadius: 22,
          blur: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GlassIcon(
                    icon: icon,
                    size: 46,
                    iconSize: 23,
                    color: AppTheme.danger,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          height: 1.25,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (message != null && message!.trim().isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  message!,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppTheme.mint,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: GlassButton(
                      key: const ValueKey('confirmar-eliminar-cancelar'),
                      label: 'Cancelar',
                      icon: Icons.close_rounded,
                      expanded: true,
                      fontSize: 13.5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 12,
                      ),
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassButton(
                      key: const ValueKey('confirmar-eliminar-aceptar'),
                      label: confirmLabel,
                      icon: icon,
                      filled: true,
                      tint: AppTheme.danger,
                      foreground: Colors.white,
                      expanded: true,
                      fontSize: 13.5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 12,
                      ),
                      onPressed: () => Navigator.of(context).pop(true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
