import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

import '../config/screen_theme.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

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
      setState(() => _error = 'Las contraseñas no coinciden.');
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
      setState(() => _error = 'No se pudo crear el negocio. Intenta de nuevo.');
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                      const GlassIcon(
                        icon: Icons.add_business_rounded,
                        size: 52,
                        iconSize: 25,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Crear perfil de negocio',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Tu inventario y tus ventas quedan separados',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.calmingSpace,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: _guardando
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Divider(
                    color: AppColors.cautiousBlue.withValues(alpha: 0.12),
                    height: 1,
                  ),
                  const SizedBox(height: 18),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 14),
                  ],
                  Text(
                    '¿QUÉ VENDES?',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _ModoOpcion(
                          icon: Icons.storefront_outlined,
                          label: 'Tienda / Abarrotes',
                          selected: _modo == 'retail',
                          onTap: () => setState(() => _modo = 'retail'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _ModoOpcion(
                          icon: Icons.restaurant_outlined,
                          label: 'Comida / Restaurante',
                          selected: _modo == 'food',
                          onTap: () => setState(() => _modo = 'food'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  GlassTextField(
                    controller: _negocio,
                    hint: 'Nombre del negocio *',
                    icon: Icons.storefront_outlined,
                    textInputAction: TextInputAction.next,
                    autofocus: true,
                    validator: (value) {
                      if (value == null || value.trim().length < 2) {
                        return 'Escribe el nombre de tu negocio';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _usuario,
                    hint: 'Usuario administrador *',
                    icon: Icons.person_outline_rounded,
                    textInputAction: TextInputAction.next,
                    validator: (value) {
                      final texto = value?.trim() ?? '';
                      if (texto.length < 3) {
                        return 'Usa al menos 3 caracteres';
                      }
                      if (texto.contains(' ')) {
                        return 'El usuario no puede tener espacios';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _password,
                    hint: 'Contraseña *',
                    icon: Icons.lock_outline_rounded,
                    obscureText: !_verPassword,
                    textInputAction: TextInputAction.next,
                    validator: (value) {
                      if ((value ?? '').length < 6) {
                        return 'Usa al menos 6 caracteres';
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
                          ? 'Ocultar contraseña'
                          : 'Mostrar contraseña',
                      onPressed: () =>
                          setState(() => _verPassword = !_verPassword),
                    ),
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _confirmar,
                    hint: 'Confirmar contraseña *',
                    icon: Icons.lock_reset_rounded,
                    obscureText: !_verPassword,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _crear(),
                    validator: (value) {
                      if ((value ?? '').isEmpty) {
                        return 'Confirma tu contraseña';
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
                          'Guarda tu usuario y contraseña. Con ellos entrarás '
                          'solo a este negocio; otros perfiles no verán tu '
                          'inventario ni tus ventas.',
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
                    label: 'Crear negocio y entrar',
                    icon: Icons.rocket_launch_rounded,
                    primary: true,
                    loading: _guardando,
                    onPressed: _guardando ? null : _crear,
                  ),
                  const SizedBox(height: 8),
                  GlassButton(
                    label: 'Cancelar',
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
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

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
                ? AppTheme.sand.withValues(alpha: 0.92)
                : const Color(0xCC1C3D42),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppTheme.sand : AppTheme.glassBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 26,
                color: selected ? AppTheme.velvetBlack : AppTheme.sand,
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: selected ? AppTheme.velvetBlack : AppTheme.ivory,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
