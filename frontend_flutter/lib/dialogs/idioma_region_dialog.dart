import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../config/screen_theme.dart';
import '../l10n/app_strings.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/country_auto_currency.dart';
import '../widgets/responsive_layout.dart';

/// Selector de idioma y región (moneda, lada de WhatsApp y zona horaria).
///
/// Si se pasa [api] (sesión abierta del dueño) también sincroniza el
/// backend con `PATCH /stores/settings`.
class IdiomaRegionDialog extends StatefulWidget {
  const IdiomaRegionDialog({super.key, this.api});

  final ApiService? api;

  static Future<void> show(BuildContext context, {ApiService? api}) {
    final theme =
        GlassThemeScope.maybeOf(context) ?? ScreenTheme.dashboardFallback;
    return showDialog<void>(
      context: context,
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: IdiomaRegionDialog(api: api),
      ),
    );
  }

  @override
  State<IdiomaRegionDialog> createState() => _IdiomaRegionDialogState();
}

class _IdiomaRegionDialogState extends State<IdiomaRegionDialog> {
  late String _idioma = AppSettings.language;
  late String _pais = _paisActual();
  bool _guardando = false;

  static String _paisActual() {
    return CountryConfig.byCode(AppSettings.country).code;
  }

  Future<void> _guardar() async {
    setState(() => _guardando = true);
    await AppSettings.configure(language: _idioma);
    await AppSettings.aplicarPais(_pais);

    final api = widget.api;
    if (api != null) {
      try {
        // Solo se envía el país: el backend deriva moneda, símbolo, lada y
        // zona horaria para evitar inconsistencias.
        final respuesta = await api.actualizarSettings({
          'language': AppSettings.language,
          'country': AppSettings.country,
        });
        if (respuesta.isNotEmpty) {
          await AppSettings.aplicarDelServidor(respuesta);
        }
      } catch (_) {
        // El cambio local queda; se reintenta al iniciar sesión.
      }
    }
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final configPais = CountryConfig.byCode(_pais);
    final acentoPais = configPais.accentColor ?? AppTheme.sand;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ResponsiveCenter(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: Responsive.anchoFormulario(
              MediaQuery.sizeOf(context).width,
              maxWidthMovil: 500,
            ),
            maxHeight: MediaQuery.sizeOf(context).height * 0.94,
          ),
          child: SingleChildScrollView(
            child: GlassContainer(
              padding: const EdgeInsets.all(22),
              borderRadius: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      GlassIcon(
                        icon: Icons.language_rounded,
                        size: 52,
                        iconSize: 26,
                        color: acentoPais,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          AppSettings.t('idioma_region'),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: AppSettings.t('cerrar'),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 14),
                  _Titulo(texto: 'IDIOMA / LANGUAGE'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final idioma in AppStrings.idiomas)
                        _Chip(
                          label: AppStrings.nombresIdioma[idioma] ?? idioma,
                          selected: _idioma == idioma,
                          onTap: () => setState(() => _idioma = idioma),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _Titulo(texto: 'PAÍS'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final config in CountryConfig.all)
                        _Chip(
                          label: '${config.animalEmoji} ${config.name}',
                          selected: _pais == config.code,
                          accentColor: config.accentColor,
                          onTap: () => setState(() => _pais = config.code),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  CountryAutoCurrencyNote(config: configPais),
                  const SizedBox(height: 10),
                  CountryPreviewBanner(config: configPais),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.schedule_rounded,
                          size: 15,
                          color: AppTheme.mint,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Zona horaria: ${configPais.timezone} '
                          '· Lada +${configPais.phoneCode}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.roseMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (ApiConfig.isAuthenticated) ...[
                    const SizedBox(height: 4),
                    Text(
                      widget.api == null
                          ? 'Se guarda en este dispositivo.'
                          : 'Se guarda aquí y en tu tienda.',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.mint.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  GlassButton(
                    label: AppSettings.t('guardar'),
                    icon: Icons.check_rounded,
                    primary: true,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    loading: _guardando,
                    onPressed: _guardando ? null : _guardar,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Titulo extends StatelessWidget {
  const _Titulo({required this.texto});

  final String texto;

  @override
  Widget build(BuildContext context) {
    return Text(
      texto,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
        color: AppTheme.mint.withValues(alpha: 0.85),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final acento = accentColor ?? AppTheme.sand;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? acento.withValues(alpha: 0.92)
                : const Color(0xCC1C3D42),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? acento : AppTheme.glassBorder),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? AppTheme.velvetBlack : AppTheme.ivory,
            ),
          ),
        ),
      ),
    );
  }
}
