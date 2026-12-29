import 'dart:async';

import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../dialogs/idioma_region_dialog.dart';
import '../dialogs/superadmin_login_dialog.dart';
import '../l10n/app_strings.dart';
import '../utils/navigation.dart';
import '../config/screen_theme.dart';
import '../dialogs/register_business_dialog.dart';
import '../services/api_service.dart';
import '../services/category_service.dart';
import '../services/offline_queue.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/marca_icono.dart';
import '../widgets/responsive_layout.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import 'admin_screen.dart';
import 'dashboard_screen.dart';
import 'food_screen.dart';
import 'hardware_screen.dart';
import 'rancho_screen.dart';

/// Pantalla 1: inicio de sesión minimalista con tarjeta Crystal Glass.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.mensaje, this.api});

  final String? mensaje;

  /// Cliente opcional (pruebas); en producción se crea uno propio.
  final ApiService? api;

  static Route<void> route({String? mensaje}) {
    return instantRoute<void>(LoginScreen(mensaje: mensaje));
  }

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _usuario;
  final _password = TextEditingController();

  ApiService? _api;
  ScreenTheme _theme = ScreenTheme.loginFallback;
  bool _verPassword = false;
  bool _cargando = false;
  bool _conectando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Recuerda el último usuario (la contraseña nunca se guarda).
    _usuario = TextEditingController(text: ApiConfig.usuarioGuardado);
    _api = widget.api ?? ApiService();
    // Al volver al login no debe quedar nada en memoria de la sesión previa.
    unawaited(OfflineQueue.instance.limpiarMemoria());
    unawaited(CategoryService.instance.limpiarTodo());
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

  /// Abre el alta de un negocio nuevo; si se crea, entra directo.
  Future<void> _crearNegocio() async {
    FocusScope.of(context).unfocus();
    if (_cargando) {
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

    await AppSettings.aplicarDelServidor({
      'language': resultado.language,
      'currency_code': resultado.currencyCode,
      'currency_symbol': resultado.currencySymbol,
      'country_phone_code': resultado.countryPhoneCode,
      'timezone': resultado.timezone,
      'country': resultado.country,
    });
    await ApiConfig.saveSession(
      token: resultado.accessToken,
      tienda: resultado.tienda,
      role: resultado.role,
      employeeName: resultado.employeeName,
      businessMode: resultado.businessMode ?? 'retail',
      storeId: resultado.storeId,
      subscriptionStatus: resultado.subscriptionStatus,
      freeItemLimit: resultado.freeItemLimit,
      subscriptionExpiresAt: resultado.subscriptionExpiresAt,
      subscriptionRecordCount: resultado.subscriptionRecordCount,
    );
    if (!mounted) {
      return;
    }
    final Route<void> destino = switch (resultado.businessMode) {
      'food' => FoodScreen.route(),
      'livestock' => RanchoScreen.route(),
      'hardware' => HardwareScreen.route(),
      _ => DashboardScreen.route(),
    };
    Navigator.of(context).pushReplacement(destino);
  }

  /// Acceso de super administrador tocando la luna.
  Future<void> _abrirAdmin() async {
    FocusScope.of(context).unfocus();
    final entro = await SuperadminLoginDialog.show(context, api: _api!);
    if (!mounted || !entro) {
      return;
    }
    Navigator.of(context).pushReplacement(AdminScreen.route());
  }

  Future<void> _entrar() async {
    FocusScope.of(context).unfocus();
    if (_cargando || !(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    setState(() {
      _cargando = true;
      _conectando = false;
      _error = null;
    });

    try {
      final resultado = await _api!.login(
        username: _usuario.text.trim(),
        password: _password.text,
        onColdStart: () {
          if (mounted) {
            setState(() => _conectando = true);
          }
        },
      );
      if (resultado.accessToken.isEmpty) {
        throw ApiException(500, 'El servidor no devolvió un token válido.');
      }
      await ApiConfig.recordarUsuario(_usuario.text);
      await AppSettings.aplicarDelServidor({
        'language': resultado.language,
        'currency_code': resultado.currencyCode,
        'currency_symbol': resultado.currencySymbol,
        'country_phone_code': resultado.countryPhoneCode,
        'timezone': resultado.timezone,
        'country': resultado.country,
      });
      await ApiConfig.saveSession(
        token: resultado.accessToken,
        tienda: resultado.tienda,
        role: resultado.role,
        employeeName: resultado.employeeName,
        // El backend es la verdad absoluta: si no manda modo, es retail.
        businessMode: resultado.businessMode ?? 'retail',
        storeId: resultado.storeId,
        subscriptionStatus: resultado.subscriptionStatus,
        freeItemLimit: resultado.freeItemLimit,
        subscriptionExpiresAt: resultado.subscriptionExpiresAt,
        subscriptionRecordCount: resultado.subscriptionRecordCount,
      );
      if (!mounted) {
        return;
      }
      // El superadmin va a su panel, nunca al POS de una tienda.
      final Route<void> destino = resultado.role == 'superadmin'
          ? AdminScreen.route()
          : switch (resultado.businessMode) {
              'food' => FoodScreen.route(),
              'livestock' => RanchoScreen.route(),
              'hardware' => HardwareScreen.route(),
              _ => DashboardScreen.route(),
            };
      Navigator.of(context).pushReplacement(destino);
    } on ApiException catch (error) {
      // El detalle real sólo se registra para depuración.
      debugPrint('Login falló: ${error.statusCode} · ${error.message}');
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.esNoAutorizado
            ? error.message
            : 'No se pudo iniciar sesión. Intenta de nuevo en unos segundos.';
      });
    } catch (error) {
      debugPrint('Login error inesperado: $error');
      if (!mounted) {
        return;
      }
      setState(
        () => _error =
            'No se pudo iniciar sesión. Intenta de nuevo en unos segundos.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _cargando = false;
          _conectando = false;
        });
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
                child: ResponsiveCenter(
                  child: LayoutBuilder(
                    builder: (context, constraints) => ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: Responsive.anchoFormulario(
                          constraints.maxWidth,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: TextButton.icon(
                              onPressed: () => IdiomaRegionDialog.show(context),
                              icon: const Icon(
                                Icons.language_rounded,
                                size: 16,
                                color: AppTheme.mint,
                              ),
                              label: Text(
                                '${AppStrings.nombresIdioma[AppSettings.language] ?? AppSettings.language}'
                                ' · ${AppSettings.currencyCode}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.mint,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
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
                                    // La luna abre el acceso de super administrador.
                                    child: Tooltip(
                                      message: 'Administración',
                                      child: InkWell(
                                        customBorder: const CircleBorder(),
                                        onTap: _cargando ? null : _abrirAdmin,
                                        child: const GlassContainer(
                                          padding: EdgeInsets.all(14),
                                          borderRadius: 24,
                                          child: MarcaIcono(size: 40),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    AppSettings.t('app_nombre'),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 28,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.8,
                                      color: AppTheme.sand,
                                    ),
                                  ),
                                  const SizedBox(height: 22),
                                  Divider(
                                    color: AppTheme.glassBorder,
                                    height: 1,
                                  ),
                                  const SizedBox(height: 22),
                                  if (_error != null) ...[
                                    GlassErrorBox(message: _error!),
                                    const SizedBox(height: 14),
                                  ],
                                  GlassTextField(
                                    controller: _usuario,
                                    hint: AppSettings.t('usuario'),
                                    icon: Icons.person_outline_rounded,
                                    textInputAction: TextInputAction.next,
                                    autofocus: _usuario.text.isEmpty,
                                    validator: (value) {
                                      if (value == null ||
                                          value.trim().isEmpty) {
                                        return AppSettings.t('escribe_usuario');
                                      }
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: 13),
                                  GlassTextField(
                                    controller: _password,
                                    hint: AppSettings.t('contrasena'),
                                    icon: Icons.lock_outline_rounded,
                                    obscureText: !_verPassword,
                                    autofocus: _usuario.text.isNotEmpty,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _entrar(),
                                    validator: (value) {
                                      if (value == null || value.isEmpty) {
                                        return AppSettings.t('escribe_contra');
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
                                      onPressed: () => setState(
                                        () => _verPassword = !_verPassword,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  GlassButton(
                                    label: AppSettings.t('entrar_panel'),
                                    icon: Icons.login_rounded,
                                    primary: true,
                                    loading: _cargando,
                                    onPressed: _cargando ? null : _entrar,
                                  ),
                                  if (_cargando && _conectando) ...[
                                    const SizedBox(height: 12),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          'Conectando con el servidor...',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppTheme.mint,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 10),
                                  GlassButton(
                                    label: AppSettings.t('crear_negocio'),
                                    icon: Icons.add_business_rounded,
                                    onPressed: _cargando ? null : _crearNegocio,
                                  ),
                                ],
                              ),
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
        ),
      ),
    );
  }
}
