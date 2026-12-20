import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/screen_theme.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Guía ultra-corta de 3 tarjetas para el primer uso.
///
/// Se muestra una sola vez (controlado con `has_seen_onboarding`) y puede
/// repetirse desde Ajustes.
class OnboardingDialog extends StatefulWidget {
  const OnboardingDialog({super.key});

  static const String prefsKey = 'has_seen_onboarding';

  static const List<(IconData, String, String)>
  pasos = <(IconData, String, String)>[
    (
      Icons.point_of_sale_rounded,
      '1. Cobra fácil',
      'Busca por nombre, escanea el código o escribe el monto con la calculadora.',
    ),
    (
      Icons.menu_book_rounded,
      '2. Tu fiado seguro',
      'Anota quién te debe, registra abonos y mándale recordatorio por WhatsApp con un toque.',
    ),
    (
      Icons.cloud_done_rounded,
      '3. Aunque no haya internet',
      'Sigue cobrando si falla la red; todo se guarda solo y se sube cuando regrese.',
    ),
  ];

  static Future<void> show(BuildContext context) {
    final theme =
        GlassThemeScope.maybeOf(context) ?? ScreenTheme.dashboardFallback;
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.70),
      builder: (_) =>
          GlassThemeScope(theme: theme, child: const OnboardingDialog()),
    );
  }

  /// Muestra la guía solo si el usuario nunca la vio.
  static Future<void> mostrarSiEsPrimeraVez(BuildContext context) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefsKey) ?? false) {
        return;
      }
      if (!context.mounted) {
        return;
      }
      await show(context);
      await prefs.setBool(prefsKey, true);
    } catch (_) {
      // Sin storage no se insiste con la guía.
    }
  }

  @override
  State<OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<OnboardingDialog> {
  final PageController _pages = PageController();
  int _indice = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ultimo = _indice == OnboardingDialog.pasos.length - 1;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: GlassContainer(
          padding: const EdgeInsets.all(22),
          borderRadius: 24,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 320,
                child: PageView.builder(
                  controller: _pages,
                  onPageChanged: (i) => setState(() => _indice = i),
                  itemCount: OnboardingDialog.pasos.length,
                  itemBuilder: (context, index) {
                    final (icon, title, description) =
                        OnboardingDialog.pasos[index];
                    return SingleChildScrollView(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          GlassIcon(
                            icon: icon,
                            size: 96,
                            iconSize: 48,
                            color: AppTheme.sand,
                          ),
                          const SizedBox(height: 22),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                              color: AppTheme.ivory,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            description,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 14.5,
                              height: 1.45,
                              color: AppTheme.mint,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < OnboardingDialog.pasos.length; i++)
                    Container(
                      width: i == _indice ? 22 : 8,
                      height: 8,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: i == _indice
                            ? AppTheme.sand
                            : AppTheme.sand.withValues(alpha: 0.30),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: GlassButton(
                      label: 'Saltar',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: GlassButton(
                      label: ultimo ? 'Entendido / Empezar' : 'Siguiente',
                      icon: ultimo
                          ? Icons.check_rounded
                          : Icons.arrow_forward_rounded,
                      primary: true,
                      fontSize: 16,
                      padding: const EdgeInsets.symmetric(vertical: 17),
                      onPressed: () {
                        if (ultimo) {
                          Navigator.of(context).pop();
                        } else {
                          _pages.nextPage(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${_indice + 1} de ${OnboardingDialog.pasos.length} · $_tituloCorto',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: AppTheme.mint.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _tituloCorto => switch (_indice) {
    0 => 'Cobrar',
    1 => 'Fiado',
    _ => 'Sin internet',
  };
}
