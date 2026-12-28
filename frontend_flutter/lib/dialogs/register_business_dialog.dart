import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import '../config/screen_theme.dart';
import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/country_auto_currency.dart';

/// Modal para crear un negocio nuevo con su propio usuario administrador.
///
/// Cada negocio queda aislado: inventario, facturas y cortes no se mezclan
/// con los de otros perfiles.
class RegisterBusinessDialog extends StatefulWidget {
  const RegisterBusinessDialog({super.key, required this.api});

  final ApiService api;

  static Future<LoginResult?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ?? GlassThemeScope.maybeOf(context) ?? ScreenTheme.loginFallback;
    return showDialog<LoginResult>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.60),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: RegisterBusinessDialog(api: api),
      ),
    );
  }

  @override
  State<RegisterBusinessDialog> createState() => _RegisterBusinessDialogState();
}

class _RegisterBusinessDialogState extends State<RegisterBusinessDialog> {
  final _formKey = GlobalKey<FormState>();
  final _negocio = TextEditingController();
  final _usuario = TextEditingController();
  final _password = TextEditingController();
  String _modo = 'retail';
  String _pais = CountryConfig.defaultCode;
  final _confirmar = TextEditingController();

  bool _verPassword = false;
  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _negocio.dispose();
    _usuario.dispose();
    _password.dispose();
    _confirmar.dispose();
    super.dispose();
  }

  Future<void> _crear() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (_password.text != _confirmar.text) {
      setState(() => _error = AppSettings.t('pass_no_coinciden'));
      return;
    }

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      final resultado = await widget.api.registrarNegocio(
        nombreTienda: _negocio.text.trim(),
        username: _usuario.text.trim(),
        password: _password.text,
        businessMode: _modo,
        country: _pais,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(resultado);
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _error = AppSettings.t('no_pudo_crear'));
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final configPais = CountryConfig.byCode(_pais);
    final acentoPais = configPais.accentColor ?? AppTheme.accent;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      GlassIcon(
                        icon: Icons.add_business_rounded,
                        size: 52,
                        iconSize: 25,
                        color: acentoPais,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppSettings.t('crear_negocio'),
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              AppSettings.t('registro_subtitulo'),
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.calmingSpace,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: AppSettings.t('cerrar'),
                        onPressed: _guardando
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Divider(
                    color: acentoPais.withValues(alpha: 0.16),
                    height: 1,
                  ),
                  const SizedBox(height: 18),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 14),
                  ],
                  Text(
                    AppSettings.t('que_vendes'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      SizedBox(
                        width: 150,
                        child: _ModoOpcion(
                          icon: Icons.storefront_outlined,
                          label: configPais.labels.store,
                          modo: 'retail',
                          selected: _modo == 'retail',
                          onTap: () => setState(() => _modo = 'retail'),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: _ModoOpcion(
                          icon: Icons.restaurant_outlined,
                          label: configPais.labels.food,
                          modo: 'food',
                          selected: _modo == 'food',
                          onTap: () => setState(() => _modo = 'food'),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: _ModoOpcion(
                          icon: Icons.pets_outlined,
                          label: AppSettings.t('modo_ganado'),
                          modo: 'livestock',
                          selected: _modo == 'livestock',
                          onTap: () => setState(() => _modo = 'livestock'),
                        ),
                      ),
                      SizedBox(
                        width: 150,
                        child: _ModoOpcion(
                          icon: Icons.handyman_outlined,
                          label: 'Ferretería',
                          modo: 'hardware',
                          selected: _modo == 'hardware',
                          onTap: () => setState(() => _modo = 'hardware'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppSettings.t('aviso_giro'),
                    style: const TextStyle(fontSize: 11, color: AppTheme.mint),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'PAÍS',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final config in CountryConfig.all)
                        _PaisChip(
                          config: config,
                          selected: _pais == config.code,
                          onTap: () => setState(() => _pais = config.code),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  CountryAutoCurrencyNote(config: configPais),
                  const SizedBox(height: 10),
                  CountryPreviewBanner(config: configPais),
                  const SizedBox(height: 14),
                  GlassTextField(
                    controller: _negocio,
                    hint: AppSettings.t('nombre_negocio'),
                    icon: Icons.storefront_outlined,
                    textInputAction: TextInputAction.next,
                    autofocus: true,
                    validator: (value) {
                      if (value == null || value.trim().length < 2) {
                        return AppSettings.t('escribe_nombre_negocio');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _usuario,
                    hint: AppSettings.t('usuario_admin'),
                    icon: Icons.person_outline_rounded,
                    textInputAction: TextInputAction.next,
                    validator: (value) {
                      final texto = value?.trim() ?? '';
                      if (texto.length < 3) {
                        return AppSettings.t('min3');
                      }
                      if (texto.contains(' ')) {
                        return AppSettings.t('sin_espacios');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _password,
                    hint: AppSettings.t('password_req'),
                    icon: Icons.lock_outline_rounded,
                    obscureText: !_verPassword,
                    textInputAction: TextInputAction.next,
                    validator: (value) {
                      if ((value ?? '').length < 6) {
                        return AppSettings.t('min6');
                      }
                      return null;
                    },
                    suffix: GlassIconButton(
                      icon: _verPassword
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 34,
                      iconSize: 17,
                      tooltip: _verPassword
                          ? AppSettings.t('ocultar_contra')
                          : AppSettings.t('mostrar_contra'),
                      onPressed: () =>
                          setState(() => _verPassword = !_verPassword),
                    ),
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _confirmar,
                    hint: AppSettings.t('confirmar_password'),
                    icon: Icons.lock_reset_rounded,
                    obscureText: !_verPassword,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _crear(),
                    validator: (value) {
                      if ((value ?? '').isEmpty) {
                        return AppSettings.t('confirma_tu_contra');
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 17,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.58),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppSettings.t('registro_aviso'),
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: AppColors.cautiousBlue.withValues(
                              alpha: 0.58,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  GlassButton(
                    label: AppSettings.t('crear_negocio_entrar'),
                    icon: Icons.rocket_launch_rounded,
                    primary: true,
                    loading: _guardando,
                    onPressed: _guardando ? null : _crear,
                  ),
                  const SizedBox(height: 8),
                  GlassButton(
                    label: AppSettings.t('cancelar'),
                    icon: Icons.close_rounded,
                    onPressed: _guardando
                        ? null
                        : () => Navigator.of(context).pop(),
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

class _ModoOpcion extends StatelessWidget {
  const _ModoOpcion({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.modo,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String modo;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accentForMode(modo)
                : const Color(0xCC1C3D42),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? AppTheme.accentForMode(modo)
                  : AppTheme.glassBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 26,
                color: selected
                    ? AppTheme.onAccentForMode(modo)
                    : AppTheme.sand,
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: selected
                      ? AppTheme.onAccentForMode(modo)
                      : AppTheme.ivory,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


/// Chip de selección de país para el alta de negocio.
class _PaisChip extends StatelessWidget {
  const _PaisChip({
    required this.config,
    required this.selected,
    required this.onTap,
  });

  final CountryConfig config;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final acento = selected
        ? (config.accentColor ?? AppTheme.sand)
        : AppTheme.glassBorder;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? acento.withValues(alpha: 0.22)
                : const Color(0xCC1C3D42),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: acento,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.public_rounded,
                size: 14,
                color: selected ? acento : AppTheme.mint,
              ),
              const SizedBox(width: 6),
              Text(
                config.name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? AppTheme.ivory : AppTheme.mint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
