import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/register_business_dialog.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import 'dashboard_screen.dart';

/// Pantalla 1: inicio de sesión con tarjeta Crystal Glass.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.mensaje});

  final String? mensaje;

  static Route<void> route({String? mensaje}) {
    return MaterialPageRoute<void>(
      builder: (_) => LoginScreen(mensaje: mensaje),
    );
  }

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _usuario = TextEditingController();
  final _password = TextEditingController();
  final _servidor = TextEditingController(text: ApiConfig.baseUrl);

  ApiService? _api;
  ScreenTheme _theme = ScreenTheme.loginFallback;
  bool _verPassword = false;
  bool _cargando = false;
  bool _mostrarServidor = ApiConfig.baseUrl.contains('localhost');
  String? _error;
  String _endpointGuardado = ApiConfig.baseUrl;

  @override
  void initState() {
    super.initState();
    _api = ApiService();
    _cargarTema();
    if (widget.mensaje != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(widget.mensaje!)));
      });
    }
  }

  @override
  void dispose() {
    _usuario.dispose();
    _password.dispose();
    _servidor.dispose();
    _api?.dispose();
    super.dispose();
  }

  Future<void> _cargarTema() async {
    final theme = await ScreenTheme.load(
      'assets/config/login_theme.json',
      fallback: ScreenTheme.loginFallback,
    );
    if (mounted) {
      setState(() => _theme = theme);
    }
  }

  Future<void> _crearNegocio() async {
    FocusScope.of(context).unfocus();
    if (_cargando) {
      return;
    }

    final normalized = ApiConfig.normalizeBaseUrl(_servidor.text);
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) {
      setState(() {
        _error =
            'La URL del servidor no es válida. '
            'Ejemplo: https://mi-api.onrender.com';
        _mostrarServidor = true;
      });
      return;
    }

    try {
      final base = await ApiConfig.saveBaseUrl(normalized);
      _endpointGuardado = base;
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo guardar la URL del servidor.');
      }
      return;
    }

    if (!mounted) {
      return;
    }

    final resultado = await RegisterBusinessDialog.show(
      context,
      api: _api!,
      theme: _theme,
    );
    if (!mounted || resultado == null) {
      return;
    }
    if (resultado.accessToken.isEmpty) {
      setState(
        () => _error =
            'El servidor no devolvió un token válido al crear el negocio.',
      );
      return;
    }

    await ApiConfig.saveSession(
      token: resultado.accessToken,
      tienda: resultado.tienda,
    );
    if (!mounted) {
      return;
    }
    Navigator.of(context).pushReplacement(DashboardScreen.route());
  }

  Future<void> _entrar() async {
    FocusScope.of(context).unfocus();
    if (_cargando || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final normalized = ApiConfig.normalizeBaseUrl(_servidor.text);
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty) {
      setState(() {
        _error =
            'La URL del servidor no es válida. '
            'Ejemplo: https://mi-api.onrender.com';
        _mostrarServidor = true;
      });
      return;
    }

    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final base = await ApiConfig.saveBaseUrl(normalized);
      _endpointGuardado = base;
      final resultado = await _api!.login(
        username: _usuario.text.trim(),
        password: _password.text,
      );
      if (resultado.accessToken.isEmpty) {
        throw ApiException(500, 'El servidor no devolvió un token válido.');
      }
      await ApiConfig.saveSession(
        token: resultado.accessToken,
        tienda: resultado.tienda,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pushReplacement(DashboardScreen.route());
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'No se pudo iniciar sesión. Intenta de nuevo.');
    } finally {
      if (mounted) {
        setState(() => _cargando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassThemeScope(
      theme: _theme,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LandscapeBackground(
          assetPath: _theme.assetPath,
          scrimOverlay: _theme.scrimOverlay,
          fallbackGradient: _theme.fallbackGradient,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 470),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GlassContainer(
                        padding: const EdgeInsets.all(28),
                        borderRadius: 26,
                        child: Form(
                          key: _formKey,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: GlassIcon(
                                  icon: Icons.nightlight_round, // luna
                                  size: 68,
                                  iconSize: 31,
                                  color: AppTheme.sand, // #D8BCA8
                                ),
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'Sistema Tienda',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Inventario y facturación en la nube',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.white.withValues(alpha: 0.68),
                                  letterSpacing: 0.1,
                                ),
                              ),
                              const SizedBox(height: 22),
                              Divider(
                                color: Colors.white.withValues(alpha: 0.12),
                                height: 1,
                              ),
                              const SizedBox(height: 22),
                              if (_error != null) ...[
                                GlassErrorBox(message: _error!),
                                const SizedBox(height: 14),
                              ],
                              GlassTextField(
                                controller: _usuario,
                                hint: 'Usuario',
                                icon: Icons.person_outline_rounded,
                                textInputAction: TextInputAction.next,
                                autofocus: true,
                                validator: (value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Escribe tu usuario';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 13),
                              GlassTextField(
                                controller: _password,
                                hint: 'Contraseña',
                                icon: Icons.lock_outline_rounded,
                                obscureText: !_verPassword,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _entrar(),
                                validator: (value) {
                                  if (value == null || value.isEmpty) {
                                    return 'Escribe tu contraseña';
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
                                  onPressed: () => setState(
                                    () => _verPassword = !_verPassword,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: _cargando
                                      ? null
                                      : () => setState(
                                          () => _mostrarServidor =
                                              !_mostrarServidor,
                                        ),
                                  icon: Icon(
                                    _mostrarServidor
                                        ? Icons.cloud_off_rounded
                                        : Icons.cloud_outlined,
                                    size: 16,
                                    color: Colors.white.withValues(alpha: 0.70),
                                  ),
                                  label: Text(
                                    _mostrarServidor
                                        ? 'Ocultar servidor'
                                        : 'Configurar servidor',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.white.withValues(
                                        alpha: 0.70,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              AnimatedCrossFade(
                                duration: const Duration(milliseconds: 220),
                                crossFadeState: _mostrarServidor
                                    ? CrossFadeState.showSecond
                                    : CrossFadeState.showFirst,
                                firstChild: const SizedBox.shrink(),
                                secondChild: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      GlassTextField(
                                        controller: _servidor,
                                        hint: 'URL de la API (Render)',
                                        icon: Icons.dns_outlined,
                                        keyboardType: TextInputType.url,
                                        enabled: !_cargando,
                                        onSubmitted: (_) => _entrar(),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Usa https://tu-servicio.onrender.com. '
                                        'Se guarda en este dispositivo.',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: Colors.white.withValues(
                                            alpha: 0.50,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              GlassButton(
                                label: 'Entrar al panel',
                                icon: Icons.login_rounded,
                                primary: true,
                                loading: _cargando,
                                onPressed: _cargando ? null : _entrar,
                              ),
                              const SizedBox(height: 10),
                              GlassButton(
                                label: 'Crear perfil de negocio',
                                icon: Icons.add_business_rounded,
                                onPressed: _cargando ? null : _crearNegocio,
                              ),
                              const SizedBox(height: 20),
                              Row(
                                children: [
                                  const GlassIcon(
                                    icon: Icons.shield_outlined,
                                    size: 32,
                                    iconSize: 16,
                                    color: AppTheme.accent,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Sesión protegida con JWT y MongoDB Atlas. '
                                      'Tus credenciales no se almacenan en la app.',
                                      style: TextStyle(
                                        fontSize: 10.8,
                                        height: 1.35,
                                        color: Colors.white.withValues(
                                          alpha: 0.55,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      GlassChip(
                        label: _endpointGuardado,
                        icon: Icons.cloud_done_outlined,
                        color: _theme.accentButton,
                        textColor: Colors.white,
                        fontSize: 10.5,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Sistema de Tienda Cloud · v1.4.2',
                        style: TextStyle(
                          fontSize: 10.5,
                          letterSpacing: 0.4,
                          color: Colors.white.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
