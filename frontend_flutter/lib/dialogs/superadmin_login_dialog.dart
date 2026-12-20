import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../config/screen_theme.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Acceso discreto al Panel de Super Administrador tocando la luna.
///
/// Solo acepta cuentas con rol `superadmin`; un dueño o cajero es rechazado.
/// Si entra, guarda la sesión y devuelve `true` para navegar al panel.
class SuperadminLoginDialog extends StatefulWidget {
  const SuperadminLoginDialog({super.key, required this.api});

  final ApiService api;

  static Future<bool> show(
    BuildContext context, {
    required ApiService api,
  }) async {
    final theme = GlassThemeScope.maybeOf(context) ?? ScreenTheme.loginFallback;
    final resultado = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.70),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: SuperadminLoginDialog(api: api),
      ),
    );
    return resultado ?? false;
  }

  @override
  State<SuperadminLoginDialog> createState() => _SuperadminLoginDialogState();
}

class _SuperadminLoginDialogState extends State<SuperadminLoginDialog> {
  final _formKey = GlobalKey<FormState>();
  final _usuario = TextEditingController();
  final _password = TextEditingController();

  bool _ver = false;
  bool _cargando = false;
  String? _error;

  @override
  void dispose() {
    _usuario.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _entrar() async {
    FocusScope.of(context).unfocus();
    if (_cargando || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final resultado = await widget.api.login(
        username: _usuario.text.trim(),
        password: _password.text,
      );
      if (!mounted) {
        return;
      }
      if (resultado.role != 'superadmin') {
        // La puerta de la luna es solo para administración.
        setState(
          () => _error = 'Esta cuenta no tiene acceso de administrador.',
        );
        return;
      }
      await ApiConfig.recordarUsuario(_usuario.text);
      await ApiConfig.saveSession(
        token: resultado.accessToken,
        tienda: resultado.tienda,
        role: resultado.role,
        employeeName: resultado.employeeName,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.esNoAutorizado
            ? error.message
            : 'No se pudo entrar como administrador. Intenta de nuevo.';
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(
        () =>
            _error = 'No se pudo entrar como administrador. Intenta de nuevo.',
      );
    } finally {
      if (mounted) {
        setState(() => _cargando = false);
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
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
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
                        icon: Icons.admin_panel_settings_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Acceso de administrador',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.ivory,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Cuenta de super administrador',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.mint,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: AppSettings.t('cerrar'),
                        onPressed: _cargando
                            ? null
                            : () => Navigator.of(context).pop(false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 16),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 14),
                  ],
                  GlassTextField(
                    controller: _usuario,
                    hint: 'Usuario administrador',
                    icon: Icons.person_outline_rounded,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    validator: (v) => (v ?? '').trim().isEmpty
                        ? AppSettings.t('escribe_usuario')
                        : null,
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _password,
                    hint: AppSettings.t('contrasena'),
                    icon: Icons.lock_outline_rounded,
                    obscureText: !_ver,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _entrar(),
                    validator: (v) => (v ?? '').isEmpty
                        ? AppSettings.t('escribe_contra')
                        : null,
                    suffix: GlassIconButton(
                      icon: _ver
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 34,
                      iconSize: 17,
                      tooltip: _ver
                          ? AppSettings.t('ocultar_contra')
                          : AppSettings.t('mostrar_contra'),
                      onPressed: () => setState(() => _ver = !_ver),
                    ),
                  ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Entrar como administrador',
                    icon: Icons.login_rounded,
                    primary: true,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    loading: _cargando,
                    onPressed: _cargando ? null : _entrar,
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
