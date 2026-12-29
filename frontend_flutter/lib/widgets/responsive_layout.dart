import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Breakpoints ligeros para tablets y laptops.
///
/// Móvil (< 600 px) se deja intacto: la app conserva su layout vertical y sus
/// restricciones de RAM en teléfonos de 2 GB. No usa `BackdropFilter`,
/// animaciones ni dependencias adicionales.
abstract final class Responsive {
  static const double movilMax = 600;
  static const double railMin = 900;
  static const double tabletMax = 1024;
  static const double maxWidthFormularios = 900;

  static bool esMovil(double ancho) => ancho < movilMax;
  static bool esTablet(double ancho) => ancho >= movilMax && ancho <= tabletMax;
  static bool esDesktop(double ancho) => ancho > tabletMax;
  static bool usaRail(double ancho) => ancho > railMin;

  /// Ancho máximo de formularios y ajustes: estrecho en móvil, hasta 900 px
  /// centrado en tablet/laptop para que no se estiren de lado a lado.
  static double anchoFormulario(double ancho, {double maxWidthMovil = 470}) =>
      esMovil(ancho) ? maxWidthMovil : maxWidthFormularios;

  /// Columnas del catálogo adaptativo del POS en tablet/desktop.
  static int columnasCatalogo(double ancho) => esDesktop(ancho) ? 4 : 3;
}

/// Centra y limita el ancho de formularios, login y ajustes en pantallas
/// grandes. En móvil (< 600 px) devuelve [child] sin envolverlo, para no
/// modificar ni un solo render object del layout actual.
class ResponsiveCenter extends StatelessWidget {
  const ResponsiveCenter({
    super.key,
    required this.child,
    this.maxWidth = Responsive.maxWidthFormularios,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (Responsive.esMovil(constraints.maxWidth)) {
          return child;
        }
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: child,
          ),
        );
      },
    );
  }
}

/// Navegación lateral compacta en pantallas grandes (> 900 px).
///
/// En móvil y tablet pequeña devuelve [child] tal cual (sin rail), conservando
/// la navegación y el rendimiento actuales.
class ResponsiveRailScaffold extends StatelessWidget {
  const ResponsiveRailScaffold({
    super.key,
    required this.destinations,
    required this.onDestinationSelected,
    this.selectedIndex = 0,
    this.trailing,
    required this.child,
  });

  final List<NavigationRailDestination> destinations;
  final ValueChanged<int> onDestinationSelected;
  final int selectedIndex;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!Responsive.usaRail(constraints.maxWidth)) {
          return child;
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NavigationRail(
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              extended: false,
              minWidth: 68,
              groupAlignment: 0,
              labelType: NavigationRailLabelType.selected,
              backgroundColor: AppTheme.velvetSurface.withValues(alpha: 0.88),
              indicatorColor: AppTheme.countryAccent.withValues(alpha: 0.20),
              selectedIconTheme: IconThemeData(
                color: AppTheme.countryAccent,
                size: 22,
              ),
              unselectedIconTheme: const IconThemeData(
                color: AppTheme.mint,
                size: 21,
              ),
              selectedLabelTextStyle: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.ivory,
              ),
              unselectedLabelTextStyle: const TextStyle(
                fontSize: 10,
                color: AppTheme.mint,
              ),
              destinations: destinations,
              trailing: trailing,
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppTheme.glassBorder,
            ),
            Expanded(child: child),
          ],
        );
      },
    );
  }
}
