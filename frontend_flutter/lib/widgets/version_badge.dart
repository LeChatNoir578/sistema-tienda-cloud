import 'package:flutter/material.dart';

import '../config/app_version.dart';
import '../theme/app_theme.dart';

/// Muestra la versión compilada para verificar qué build cargó el celular.
class AppVersionLabel extends StatelessWidget {
  const AppVersionLabel({super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      AppVersion.display,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
        color: AppTheme.mint.withValues(alpha: 0.85),
      ),
    );
  }
}

/// Renglón informativo (no seleccionable) para el menú de ajustes.
PopupMenuEntry<String> appVersionMenuItem() {
  return PopupMenuItem<String>(
    enabled: false,
    height: 30,
    padding: EdgeInsets.zero,
    child: Center(
      child: Text(
        AppVersion.display,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          color: AppTheme.mint.withValues(alpha: 0.85),
        ),
      ),
    ),
  );
}
