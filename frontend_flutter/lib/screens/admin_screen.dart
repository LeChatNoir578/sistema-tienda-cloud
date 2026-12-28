import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../config/api_config.dart';
import '../config/country_config.dart';
import '../config/screen_theme.dart';
import '../models/admin.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/category_dropdown.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/version_badge.dart';
import 'dashboard_screen.dart';
import 'food_screen.dart';
import 'hardware_screen.dart';
import 'login_screen.dart';
import 'rancho_screen.dart';

/// Panel de Super Administrador: tiendas, actividad y errores.
///
/// Sólo se abre con una cuenta `superadmin`; nunca es visible para dueños
/// ni cajeros.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route() => instantRoute<void>(const AdminScreen());

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

const Map<String, String> _accionesLegibles = <String, String>{
  'delete_product': 'Borró producto',
  'update_price': 'Cambió precio',
  'cancel_invoice': 'Canceló venta',
  'delete_debtor': 'Eliminó deudor',
  'deactivate_employee': 'Desactivó empleado',
  'employee_deactivated': 'Desactivó empleado',
  'employee_activated': 'Activó empleado',
  'store_suspended': 'Suspendió tienda',
  'store_reactivated': 'Reactivó tienda',
  'store_read_only': 'Puso en solo lectura',
  'plan_changed': 'Cambió plan',
  'mode_changed': 'Cambió tipo de negocio',
  'country_changed': 'Cambió país de la tienda',
  'subscription_activated': 'Activó / renovó suscripción',
  'subscription_expired': 'Venció suscripción',
  'voice_burst_create': 'Registró lote por IA',
  'support_access': 'Acceso de soporte',
  'reset_access': 'Restableció acceso',
};

class _AdminScreenState extends State<AdminScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.dashboardFallback;

  int _seccion = 0;
  List<AdminStore> _tiendas = <AdminStore>[];
  List<AuditLog> _actividad = <AuditLog>[];
  List<ApiErrorLog> _errores = <ApiErrorLog>[];
  List<AdminSuscripcion> _suscripciones = <AdminSuscripcion>[];

  bool _cargandoTiendas = true;
  bool _cargandoActividad = false;
  bool _cargandoErrores = false;
  bool _cargandoSuscripciones = false;
  String? _errorTiendas;
  String? _errorSuscripciones;
  final Set<String> _ocupadosSuscripcion = <String>{};
  final TextEditingController _busquedaSuscripciones = TextEditingController();
  String? _filtroTienda;
  String? _filtroAccion;
  final Set<String> _ocupados = <String>{};

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _cargarTiendas();
  }

  @override
  void dispose() {
    _busquedaSuscripciones.dispose();
    _api.dispose();
    super.dispose();
  }

  List<AdminSuscripcion> get _suscripcionesFiltradas {
    final q = _busquedaSuscripciones.text.trim().toLowerCase();
    if (q.isEmpty) return _suscripciones;
    return _suscripciones
        .where(
          (s) =>
              s.nombre.toLowerCase().contains(q) ||
              s.id.toLowerCase().contains(q),
        )
        .toList();
  }

  Future<void> _cargarTiendas() async {
    if (mounted) {
      setState(() {
        if (_tiendas.isEmpty) _cargandoTiendas = true;
        _errorTiendas = null;
      });
    }
    try {
      final lista = await _api.getAdminStores();
      if (!mounted) return;
      setState(() {
        _tiendas = lista;
        _cargandoTiendas = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorTiendas = error.message;
        _cargandoTiendas = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorTiendas = 'No se pudo cargar la lista de tiendas.';
        _cargandoTiendas = false;
      });
    }
  }

  Future<void> _cargarActividad() async {
    setState(() {
      _cargandoActividad = true;
    });
    try {
      final lista = await _api.getAuditLogs(
        storeId: _filtroTienda,
        action: _filtroAccion,
      );
      if (!mounted) return;
      setState(() {
        _actividad = lista;
        _cargandoActividad = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _cargandoActividad = false);
      _snack(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _cargandoActividad = false);
      _snack('No se pudo cargar la actividad.');
    }
  }

  Future<void> _cargarErrores() async {
    setState(() {
      _cargandoErrores = true;
    });
    try {
      final lista = await _api.getAdminErrors();
      if (!mounted) return;
      setState(() {
        _errores = lista;
        _cargandoErrores = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _cargandoErrores = false);
      _snack(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _cargandoErrores = false);
      _snack('No se pudieron cargar los errores.');
    }
  }

  void _cambiarSeccion(int seccion) {
    if (_seccion == seccion) return;
    if (seccion == 3 && !ApiConfig.isSuperAdmin) return;
    setState(() => _seccion = seccion);
    if (seccion == 1 && _actividad.isEmpty && !_cargandoActividad) {
      _cargarActividad();
    }
    if (seccion == 2 && _errores.isEmpty && !_cargandoErrores) {
      _cargarErrores();
    }
    if (seccion == 3 && _suscripciones.isEmpty && !_cargandoSuscripciones) {
      _cargarSuscripciones();
    }
  }

  Future<void> _cargarSuscripciones({bool silencioso = false}) async {
    if (!silencioso) {
      setState(() {
        _cargandoSuscripciones = true;
        _errorSuscripciones = null;
      });
    }
    try {
      final lista = await _api.getAdminSubscriptions();
      if (!mounted) return;
      setState(() {
        _suscripciones = lista;
        _cargandoSuscripciones = false;
        _errorSuscripciones = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorSuscripciones = error.message;
        _cargandoSuscripciones = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorSuscripciones = 'No se pudieron cargar las suscripciones.';
        _cargandoSuscripciones = false;
      });
    }
  }

  Future<void> _activarSuscripcion(
    AdminSuscripcion suscripcion,
    Object days,
  ) async {
    if (_ocupadosSuscripcion.contains(suscripcion.id)) return;
    setState(() => _ocupadosSuscripcion.add(suscripcion.id));
    try {
      await _api.activarPlanAdmin(
        suscripcion.id,
        days: days,
        notes: days == 'lifetime'
            ? 'Panel Super Admin · Vitalicio'
            : 'Panel Super Admin · +$days días',
      );
      if (!mounted) return;
      await _cargarSuscripciones(silencioso: true);
      _snack(
        days == 'lifetime'
            ? 'Plan vitalicio activado.'
            : 'Plan activado por $days días.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) {
        setState(() => _ocupadosSuscripcion.remove(suscripcion.id));
      }
    }
  }

  Future<void> _expirarSuscripcion(AdminSuscripcion suscripcion) async {
    if (_ocupadosSuscripcion.contains(suscripcion.id)) return;
    if (suscripcion.esVitalicio) {
      _snack('Una suscripción vitalicia no puede expirarse.');
      return;
    }
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Suspender suscripción?'),
        content: Text(
          '${suscripcion.nombre} pasará a modo solo lectura. '
          'No se borrará ningún dato.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Sí, suspender',
              style: TextStyle(color: AppTheme.terracottaLight),
            ),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;

    setState(() => _ocupadosSuscripcion.add(suscripcion.id));
    try {
      await _api.expirarPlanAdmin(suscripcion.id);
      if (!mounted) return;
      await _cargarSuscripciones(silencioso: true);
      _snack('Suscripción suspendida.');
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) {
        setState(() => _ocupadosSuscripcion.remove(suscripcion.id));
      }
    }
  }

  void _snack(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(AppSettings.traducirLibre(mensaje))),
      );
  }

  Future<void> _cambiarEstado(AdminStore tienda, String nuevo) async {
    if (_ocupados.contains(tienda.id)) return;
    if (nuevo == 'suspended') {
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppTheme.glassSurface,
          title: const Text('¿Suspender tienda?'),
          content: Text(
            '${tienda.nombre} no podrá entrar hasta que la reactives. '
            'Sus datos no se borran.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text(
                'Suspender',
                style: TextStyle(color: AppTheme.terracottaLight),
              ),
            ),
          ],
        ),
      );
      if (confirmar != true) return;
    }

    setState(() => _ocupados.add(tienda.id));
    try {
      final actualizada = await _api.cambiarEstadoTienda(tienda.id, nuevo);
      if (!mounted) return;
      setState(() {
        final index = _tiendas.indexWhere((t) => t.id == tienda.id);
        if (index >= 0) _tiendas[index] = actualizada;
      });
      _snack(switch (nuevo) {
        'suspended' => '${tienda.nombre} suspendida.',
        'read_only' => '${tienda.nombre} en solo lectura.',
        _ => '${tienda.nombre} reactivada.',
      });
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) setState(() => _ocupados.remove(tienda.id));
    }
  }

  Future<void> _abrirModo(AdminStore tienda) async {
    final countryConfig = CountryConfig.byCode(tienda.country);
    String etiqueta(String modo) =>
        countryConfig.labels.forBusinessMode(modo);
    IconData icono(String modo) => switch (modo) {
      'food' => Icons.restaurant_outlined,
      'livestock' => Icons.pets_outlined,
      'hardware' => Icons.handyman_outlined,
      _ => Icons.storefront_outlined,
    };
    const modos = <String>['retail', 'food', 'livestock', 'hardware'];
    final elegido = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('Tipo de negocio'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final modo in modos)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.of(context).pop(modo),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: tienda.businessMode == modo
                              ? AppTheme.accentForMode(modo)
                              : const Color(0xCC1C3D42),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: tienda.businessMode == modo
                                ? AppTheme.accentForMode(modo)
                                : AppTheme.glassBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              icono(modo),
                              size: 20,
                              color: tienda.businessMode == modo
                                  ? AppTheme.onAccentForMode(modo)
                                  : AppTheme.accentForMode(modo),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                etiqueta(modo),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: tienda.businessMode == modo
                                      ? AppTheme.onAccentForMode(modo)
                                      : AppTheme.ivory,
                                ),
                              ),
                            ),
                            if (tienda.businessMode == modo)
                              Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: AppTheme.onAccentForMode(modo),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (elegido == null || elegido == tienda.businessMode) return;
    if (_ocupados.contains(tienda.id)) return;
    setState(() => _ocupados.add(tienda.id));
    try {
      final actualizada = await _api.cambiarModoAdmin(tienda.id, elegido);
      if (!mounted) return;
      setState(() {
        final index = _tiendas.indexWhere((t) => t.id == tienda.id);
        if (index >= 0) _tiendas[index] = actualizada;
      });
      // El giro cambió en el panel: invalida categorías/productos en caché.
      await ApiConfig.limpiarCachesDeContexto();
      if (!mounted) return;
      _snack(
        '${tienda.nombre}: tipo de negocio ${etiqueta(actualizada.businessMode)}.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) setState(() => _ocupados.remove(tienda.id));
    }
  }

  Future<void> _abrirPais(AdminStore tienda) async {
    final actual = CountryConfig.byCode(tienda.country).code;
    final elegido = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('País de la tienda'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final config in CountryConfig.all)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.of(context).pop(config.code),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: actual == config.code
                              ? config.accentColor ??
                                    AppTheme.accentForMode('retail')
                              : const Color(0xCC1C3D42),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: actual == config.code
                                ? config.accentColor ??
                                      AppTheme.accentForMode('retail')
                                : AppTheme.glassBorder,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.public_rounded,
                              size: 20,
                              color: actual == config.code
                                  ? AppTheme.velvetBlack
                                  : AppTheme.sand,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    config.name,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: actual == config.code
                                          ? AppTheme.velvetBlack
                                          : AppTheme.ivory,
                                    ),
                                  ),
                                  Text(
                                    '${config.code} · ${config.currencyCode} '
                                    '${config.currencySymbol} · +${config.phoneCode}',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: actual == config.code
                                          ? AppTheme.velvetBlack.withValues(
                                              alpha: 0.72,
                                            )
                                          : AppTheme.mint,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (actual == config.code)
                              const Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: AppTheme.velvetBlack,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    );
    if (elegido == null || elegido == actual) return;
    if (_ocupados.contains(tienda.id)) return;
    setState(() => _ocupados.add(tienda.id));
    try {
      final actualizada = await _api.cambiarPaisAdmin(tienda.id, elegido);
      if (!mounted) return;
      setState(() {
        final index = _tiendas.indexWhere((t) => t.id == tienda.id);
        if (index >= 0) _tiendas[index] = actualizada;
      });
      if (!mounted) return;
      _snack(
        '${tienda.nombre}: país ${CountryConfig.byCode(actualizada.country).name}.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) setState(() => _ocupados.remove(tienda.id));
    }
  }

  Future<void> _abrirPlan(AdminStore tienda) async {
    final actualizada = await _PlanDialog.show(
      context,
      api: _api,
      tienda: tienda,
      theme: _theme,
    );
    if (!mounted || actualizada == null) return;
    setState(() {
      final index = _tiendas.indexWhere((t) => t.id == tienda.id);
      if (index >= 0) _tiendas[index] = actualizada;
    });
    _snack('Plan de ${tienda.nombre} actualizado.');
  }

  Future<void> _abrirReset(AdminStore tienda) async {
    final mensaje = await _ResetDialog.show(
      context,
      api: _api,
      tienda: tienda,
      theme: _theme,
    );
    if (!mounted || mensaje == null) return;
    _snack(mensaje);
  }

  /// Abre el módulo real sin cambiar de modo ni tocar la tienda.
  Future<void> _abrirModuloPrueba() async {
    // Al entrar al módulo desde el panel se descartan vista previa y cachés
    // de categorías/productos de la sesión administrativa anterior.
    await ApiConfig.setPreviewBusinessMode(null);
    await ApiConfig.limpiarCachesDeContexto();
    if (!mounted) return;
    final modo = ApiConfig.businessMode;
    Navigator.of(context).push(switch (modo) {
      'food' => FoodScreen.route(),
      'livestock' => RanchoScreen.route(),
      'hardware' => HardwareScreen.route(),
      _ => DashboardScreen.route(),
    });
  }

  /// Vista previa en memoria: nunca cambia el business_mode real.
  Future<void> _previewMode(String modo) async {
    if (!ApiConfig.isSuperAdmin) return;
    await ApiConfig.setPreviewBusinessMode(modo);
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(switch (modo) {
      'food' => FoodScreen.route(),
      'livestock' => RanchoScreen.route(),
      'hardware' => HardwareScreen.route(),
      _ => DashboardScreen.route(),
    }, (route) => false);
  }

  Future<void> _cerrarSesion() async {
    await ApiConfig.clearSession();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushAndRemoveUntil(LoginScreen.route(), (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    return GlassThemeScope(
      theme: _theme,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LandscapeBackground(
          safeArea: true,
          assetPath: _theme.assetPath,
          scrimOverlay: _theme.scrimOverlay,
          fallbackGradient: _theme.fallbackGradient,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(),
                const SizedBox(height: 10),
                _buildSelector(),
                const SizedBox(height: 10),
                _buildPreviewModes(),
                const SizedBox(height: 10),
                Expanded(
                  child: switch (_seccion) {
                    1 => _buildActividad(),
                    2 => _buildErrores(),
                    3 => _buildSuscripciones(),
                    _ => _buildTiendas(),
                  },
                ),
                const SizedBox(height: 6),
                const AppVersionLabel(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 20,
      child: Row(
        children: [
          GlassIcon(
            icon: Icons.admin_panel_settings_outlined,
            size: 44,
            iconSize: 22,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Panel de Administrador',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.ivory,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Super Admin · todas las tiendas',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.storefront_outlined,
            tooltip: 'Abrir módulo de la tienda',
            onPressed: _abrirModuloPrueba,
          ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Actualizar',
            onPressed: _cargandoTiendas ? null : _cargarTiendas,
          ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: Icons.logout_rounded,
            tooltip: 'Cerrar sesión',
            onPressed: _cerrarSesion,
          ),
        ],
      ),
    );
  }

  Widget _buildSelector() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.glassSurface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _AdminTab(
              label: 'Tiendas',
              icon: Icons.storefront_outlined,
              selected: _seccion == 0,
              onTap: () => _cambiarSeccion(0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _AdminTab(
              label: 'Actividad',
              icon: Icons.history_rounded,
              selected: _seccion == 1,
              onTap: () => _cambiarSeccion(1),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _AdminTab(
              label: 'Errores',
              icon: Icons.bug_report_outlined,
              selected: _seccion == 2,
              onTap: () => _cambiarSeccion(2),
            ),
          ),
          if (ApiConfig.isSuperAdmin) ...[
            const SizedBox(width: 4),
            Expanded(
              child: _AdminTab(
                label: 'Suscripciones',
                icon: Icons.workspace_premium_outlined,
                selected: _seccion == 3,
                onTap: () => _cambiarSeccion(3),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSuscripciones() {
    if (!ApiConfig.isSuperAdmin) {
      return const GlassEmptyState(
        icon: Icons.lock_outline_rounded,
        title: 'Solo Super Admin',
        message: 'Esta sección administra los planes de las tiendas.',
      );
    }
    if (_cargandoSuscripciones && _suscripciones.isEmpty) {
      return const GlassLoading(message: 'Cargando suscripciones...');
    }
    if (_errorSuscripciones != null && _suscripciones.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _errorSuscripciones!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargarSuscripciones,
          ),
        ),
      );
    }

    final filtradas = _suscripcionesFiltradas;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassTextField(
          controller: _busquedaSuscripciones,
          hint: 'Buscar por negocio o store_id',
          icon: Icons.search_rounded,
          onChanged: (_) => setState(() {}),
          suffix: _busquedaSuscripciones.text.isEmpty
              ? null
              : GlassIconButton(
                  icon: Icons.close_rounded,
                  size: 32,
                  iconSize: 16,
                  tooltip: 'Limpiar búsqueda',
                  onPressed: () {
                    _busquedaSuscripciones.clear();
                    setState(() {});
                  },
                ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: filtradas.isEmpty
              ? GlassEmptyState(
                  icon: _suscripciones.isEmpty
                      ? Icons.workspace_premium_outlined
                      : Icons.search_off_rounded,
                  title: _suscripciones.isEmpty
                      ? 'Sin negocios'
                      : 'Sin resultados',
                  message: _suscripciones.isEmpty
                      ? 'Cuando existan tiendas aparecerán aquí sus planes.'
                      : 'Prueba con otro nombre o store_id.',
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('admin_suscripciones'),
                  addAutomaticKeepAlives: false,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: filtradas.length,
                  itemBuilder: (context, index) {
                    final s = filtradas[index];
                    final ocupado = _ocupadosSuscripcion.contains(s.id);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _SuscripcionCard(
                        suscripcion: s,
                        ocupado: ocupado,
                        on30: () => _activarSuscripcion(s, 30),
                        on90: () => _activarSuscripcion(s, 90),
                        on365: () => _activarSuscripcion(s, 365),
                        onLifetime: () => _activarSuscripcion(s, 'lifetime'),
                        onExpire: () => _expirarSuscripcion(s),
                        onCopiar: () async {
                          await Clipboard.setData(ClipboardData(text: s.id));
                          _snack('ID copiado: ${s.id}');
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// Cuatro accesos de sólo lectura a las pantallas de cada giro.
  Widget _buildPreviewModes() {
    const modos = <(String, String, IconData)>[
      ('retail', 'Tienda', Icons.storefront_outlined),
      ('food', 'Comida', Icons.restaurant_outlined),
      ('livestock', 'Ganado', Icons.pets_outlined),
      ('hardware', 'Ferretería', Icons.handyman_outlined),
    ];
    return GlassContainer(
      padding: const EdgeInsets.all(10),
      borderRadius: 16,
      blur: 0,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.visibility_outlined,
                size: 16,
                color: AppTheme.sand,
              ),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Probar / Previsualizar Pantallas',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              Text(
                'Solo vista',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.mint.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < modos.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _PreviewModeCard(
                    modo: modos[i].$1,
                    label: modos[i].$2,
                    icon: modos[i].$3,
                    onTap: () => _previewMode(modos[i].$1),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ------------------------------ Tiendas ------------------------------
  Widget _buildTiendas() {
    if (_cargandoTiendas) {
      return const GlassLoading(message: 'Cargando tiendas...');
    }
    if (_errorTiendas != null && _tiendas.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _errorTiendas!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargarTiendas,
          ),
        ),
      );
    }
    if (_tiendas.isEmpty) {
      return const GlassEmptyState(
        icon: Icons.storefront_outlined,
        title: 'Sin tiendas',
        message: 'Aún no hay tiendas registradas.',
      );
    }

    return ListView.builder(
      key: const PageStorageKey<String>('admin_tiendas'),
      addAutomaticKeepAlives: false,
      scrollCacheExtent: const ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _tiendas.length,
      itemBuilder: (context, index) {
        final tienda = _tiendas[index];
        return Padding(
          key: ValueKey(tienda.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _TiendaCard(
            tienda: tienda,
            ocupada: _ocupados.contains(tienda.id),
            onEstado: (estado) => _cambiarEstado(tienda, estado),
            onPlan: () => _abrirPlan(tienda),
            onModo: () => _abrirModo(tienda),
            onPais: () => _abrirPais(tienda),
            onReset: () => _abrirReset(tienda),
          ),
        );
      },
    );
  }

  // ------------------------------ Actividad ------------------------------
  Widget _buildActividad() {
    final tiendas = [
      const CategoryOption(value: '', label: 'Todas las tiendas'),
      for (final tienda in _tiendas)
        CategoryOption(value: tienda.id, label: tienda.nombre),
    ];
    final acciones = [
      const CategoryOption(value: '', label: 'Todas las acciones'),
      for (final entry in _accionesLegibles.entries)
        CategoryOption(value: entry.key, label: entry.value),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: CategoryDropdown(
                value: _filtroTienda ?? '',
                hint: 'Todas las tiendas',
                icon: Icons.storefront_outlined,
                options: tiendas,
                onChanged: (v) {
                  setState(() => _filtroTienda = v.isEmpty ? null : v);
                  _cargarActividad();
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: CategoryDropdown(
                value: _filtroAccion ?? '',
                hint: 'Todas las acciones',
                icon: Icons.filter_list_rounded,
                options: acciones,
                onChanged: (v) {
                  setState(() => _filtroAccion = v.isEmpty ? null : v);
                  _cargarActividad();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _cargandoActividad
              ? const GlassLoading(message: 'Cargando actividad...')
              : _actividad.isEmpty
              ? const GlassEmptyState(
                  icon: Icons.history_rounded,
                  title: 'Sin actividad',
                  message: 'Aún no hay movimientos registrados.',
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('admin_actividad'),
                  addAutomaticKeepAlives: false,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _actividad.length,
                  itemBuilder: (context, index) =>
                      _ActividadCard(log: _actividad[index]),
                ),
        ),
      ],
    );
  }

  // ------------------------------ Errores ------------------------------
  Widget _buildErrores() {
    if (_cargandoErrores) {
      return const GlassLoading(message: 'Cargando errores...');
    }
    if (_errores.isEmpty) {
      return GlassEmptyState(
        icon: Icons.check_circle_outline_rounded,
        title: 'Sin errores recientes',
        message: 'La API no ha reportado fallas últimamente.',
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Actualizar',
            icon: Icons.refresh_rounded,
            onPressed: _cargarErrores,
          ),
        ),
      );
    }
    return ListView.builder(
      key: const PageStorageKey<String>('admin_errores'),
      addAutomaticKeepAlives: false,
      scrollCacheExtent: const ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _errores.length,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _ErrorCard(error: _errores[index]),
      ),
    );
  }
}

// -------------------------------------------------------------------------
// Widgets
// -------------------------------------------------------------------------
/// Tarjeta compacta de vista previa con el acento de su giro.
class _PreviewModeCard extends StatelessWidget {
  const _PreviewModeCard({
    required this.modo,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String modo;
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentForMode(modo);
    return Tooltip(
      message: 'Ver pantalla de $label',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            decoration: BoxDecoration(
              color: acento.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: acento.withValues(alpha: 0.55)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: acento),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AdminTab extends StatelessWidget {
  const _AdminTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? AppTheme.sand : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? AppTheme.velvetBlack : AppTheme.sand,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? AppTheme.velvetBlack : AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color, this.icon});

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.50)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

String _estadoLabel(String estado) => switch (estado) {
  'suspended' => 'Suspendida',
  'read_only' => 'Solo lectura',
  _ => 'Activa',
};

Color _estadoColor(String estado) => switch (estado) {
  'suspended' => AppTheme.danger,
  'read_only' => AppTheme.amber,
  _ => AppTheme.success,
};

String _pagoLabel(String pago) => switch (pago) {
  'paid' => 'Pagado',
  'overdue' => 'Vencido',
  _ => 'Pendiente',
};

Color _pagoColor(String pago) => switch (pago) {
  'paid' => AppTheme.success,
  'overdue' => AppTheme.danger,
  _ => AppTheme.amber,
};

String _planLabel(String plan) => switch (plan) {
  'monthly' => 'Mensual',
  'annual' => 'Anual',
  _ => 'Piloto',
};

String _modoLabel(String modo) => switch (modo) {
  'food' => 'Comida',
  'livestock' => 'Ganado',
  'hardware' => 'Ferretería',
  _ => 'Tienda',
};

String _idCorto(String id) {
  if (id.length <= 14) return id;
  return '${id.substring(0, 8)}…${id.substring(id.length - 4)}';
}

String _fechaCorta(DateTime? fecha) {
  if (fecha == null) return '';
  final local = fecha.toLocal();
  String dos(int v) => v.toString().padLeft(2, '0');
  return '${dos(local.day)}/${dos(local.month)}/${local.year}';
}

String _suscripcionLabel(AdminSuscripcion s) => switch (s.subscriptionStatus) {
  'preview' => 'Exploración',
  'trial' => 'Exploración',
  'active' =>
    s.subscriptionExpiresAt == null
        ? 'Activo'
        : 'Activo hasta ${_fechaCorta(s.subscriptionExpiresAt)}',
  'expired' => 'Vencido',
  _ => 'Vitalicio',
};

Color _suscripcionColor(String estado) => switch (estado) {
  'preview' => AppTheme.sand,
  'trial' => AppTheme.amber,
  'active' => AppTheme.success,
  'expired' => AppTheme.danger,
  _ => AppTheme.sand,
};

/// Plan de una tienda con acciones rápidas de activación.
class _SuscripcionCard extends StatelessWidget {
  const _SuscripcionCard({
    required this.suscripcion,
    required this.ocupado,
    required this.on30,
    required this.on90,
    required this.on365,
    required this.onLifetime,
    required this.onExpire,
    required this.onCopiar,
  });

  final AdminSuscripcion suscripcion;
  final bool ocupado;
  final VoidCallback on30;
  final VoidCallback on90;
  final VoidCallback on365;
  final VoidCallback onLifetime;
  final VoidCallback onExpire;
  final VoidCallback onCopiar;

  @override
  Widget build(BuildContext context) {
    final s = suscripcion;
    final acento = AppTheme.accentForMode(s.businessMode);
    final color = _suscripcionColor(s.subscriptionStatus);
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s.nombre,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppTheme.ivory,
            ),
          ),
          const SizedBox(height: 3),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _Badge(label: _modoLabel(s.businessMode), color: acento),
              _Badge(
                label: _suscripcionLabel(s),
                color: color,
                icon: s.soloLectura
                    ? Icons.lock_clock_rounded
                    : Icons.verified_outlined,
              ),
              if (s.porVencer)
                _Badge(
                  label: 'Por vencer (${s.diasParaVencer}d)',
                  color: AppTheme.acentoHardware,
                  icon: Icons.schedule_rounded,
                ),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              const Icon(
                Icons.fingerprint_rounded,
                size: 14,
                color: AppTheme.mint,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'ID: ${_idCorto(s.id)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: AppTheme.mint),
                ),
              ),
              GlassIconButton(
                icon: Icons.copy_rounded,
                size: 28,
                iconSize: 14,
                color: AppTheme.sand,
                tooltip: 'Copiar ID',
                onPressed: ocupado ? null : onCopiar,
              ),
            ],
          ),
          Text(
            '${s.recordCount}/${s.freeItemLimit} registros'
            '${s.esVitalicio || s.subscriptionExpiresAt == null ? '' : ' · vence ${_fechaCorta(s.subscriptionExpiresAt)}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
          ),
          if (s.lastPaymentAt != null)
            Text(
              'Último pago: ${_fechaCorta(s.lastPaymentAt)}'
              '${(s.lastPaymentNotes ?? '').isEmpty ? '' : ' · ${s.lastPaymentNotes}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10.5, color: AppTheme.mint),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _MiniAccion(
                label: '+ 30 días',
                icon: Icons.add_rounded,
                onTap: ocupado ? null : on30,
              ),
              _MiniAccion(
                label: '+ 90 días',
                icon: Icons.add_rounded,
                onTap: ocupado ? null : on90,
              ),
              _MiniAccion(
                label: '+ 1 año',
                icon: Icons.event_available_rounded,
                onTap: ocupado ? null : on365,
              ),
              _MiniAccion(
                label: 'Vitalicio',
                icon: Icons.all_inclusive_rounded,
                destacado: true,
                onTap: ocupado ? null : onLifetime,
              ),
              if (!s.esVitalicio)
                _MiniAccion(
                  label: 'Suspender',
                  icon: Icons.block_rounded,
                  onTap: ocupado ? null : onExpire,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TiendaCard extends StatelessWidget {
  const _TiendaCard({
    required this.tienda,
    required this.ocupada,
    required this.onEstado,
    required this.onPlan,
    required this.onModo,
    required this.onPais,
    required this.onReset,
  });

  final AdminStore tienda;
  final bool ocupada;
  final ValueChanged<String> onEstado;
  final VoidCallback onPlan;
  final VoidCallback onModo;
  final VoidCallback onPais;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final countryConfig = CountryConfig.byCode(tienda.country);
    final acentoPais = countryConfig.accentColor ?? AppTheme.sand;
    final acentoModo = tienda.businessMode == 'retail'
        ? acentoPais
        : AppTheme.accentForMode(tienda.businessMode);
    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.storefront_rounded,
                size: 28,
                color: acentoPais,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tienda.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              if (ocupada)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _Badge(
                label: _estadoLabel(tienda.status),
                color: _estadoColor(tienda.status),
                icon: Icons.circle,
              ),
              _Badge(
                label: _pagoLabel(tienda.paymentStatus),
                color: _pagoColor(tienda.paymentStatus),
                icon: Icons.payments_outlined,
              ),
              _Badge(
                label: 'Plan ${_planLabel(tienda.plan)}',
                color: AppTheme.sand,
                icon: Icons.workspace_premium_outlined,
              ),
              _Badge(
                label: countryConfig.labels.forBusinessMode(
                  tienda.businessMode,
                ),
                color: acentoModo,
                icon: Icons.swap_horiz_rounded,
              ),
              _Badge(
                label: '${countryConfig.name} (${tienda.country})',
                color: acentoPais,
                icon: Icons.public_rounded,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Última venta: ${tienda.lastSaleAt == null ? 'sin ventas' : formatDate(tienda.lastSaleAt)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.roseMuted),
          ),
          Text(
            'Última sincronización: ${tienda.lastSyncAt == null ? 'sin datos' : formatDate(tienda.lastSyncAt)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.roseMuted),
          ),
          if (tienda.paidUntil != null)
            Text(
              'Pagado hasta: ${formatDate(tienda.paidUntil)}',
              style: const TextStyle(fontSize: 11.5, color: AppTheme.roseMuted),
            ),
          const SizedBox(height: 4),
          Text(
            '${tienda.productos} productos · ${tienda.ventas} ventas · '
            '${tienda.usuarios} usuarios',
            style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!tienda.suspendida)
                _MiniAccion(
                  label: 'Suspender',
                  icon: Icons.pause_circle_outline_rounded,
                  onTap: ocupada ? null : () => onEstado('suspended'),
                ),
              if (!tienda.activa)
                _MiniAccion(
                  label: 'Reactivar',
                  icon: Icons.play_circle_outline_rounded,
                  destacado: true,
                  onTap: ocupada ? null : () => onEstado('active'),
                ),
              if (!tienda.soloLectura)
                _MiniAccion(
                  label: 'Solo lectura',
                  icon: Icons.lock_outline_rounded,
                  onTap: ocupada ? null : () => onEstado('read_only'),
                ),
              _MiniAccion(
                label: 'Tipo de negocio',
                icon: Icons.swap_horiz_rounded,
                onTap: ocupada ? null : onModo,
              ),
              _MiniAccion(
                label: 'País',
                icon: Icons.public_rounded,
                onTap: ocupada ? null : onPais,
              ),
              _MiniAccion(
                label: 'Extender piloto / Plan',
                icon: Icons.workspace_premium_outlined,
                onTap: ocupada ? null : onPlan,
              ),
              _MiniAccion(
                label: 'Restablecer acceso',
                icon: Icons.key_rounded,
                onTap: ocupada ? null : onReset,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniAccion extends StatelessWidget {
  const _MiniAccion({
    required this.label,
    required this.icon,
    this.onTap,
    this.destacado = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final bool destacado;

  @override
  Widget build(BuildContext context) {
    final color = destacado ? AppTheme.velvetBlack : AppTheme.sand;
    return Material(
      color: destacado ? AppTheme.sand : const Color(0xCC1C3D42),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActividadCard extends StatelessWidget {
  const _ActividadCard({required this.log});

  final AuditLog log;

  @override
  Widget build(BuildContext context) {
    final detalle = log.detalleTexto;
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: AppTheme.sand),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _accionesLegibles[log.action] ?? log.action,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              Text(
                formatDate(log.createdAt),
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppTheme.roseMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${log.actorName ?? 'Sistema'} (${log.actorRole ?? 'system'})'
            '${(log.storeName ?? '').isEmpty ? '' : ' · ${log.storeName}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
          ),
          if (detalle.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              detalle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppTheme.roseMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.error});

  final ApiErrorLog error;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.danger.withValues(alpha: 0.45),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppTheme.danger.withValues(alpha: 0.12),
          const Color(0xB31F3B40),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.bug_report_outlined,
                size: 18,
                color: AppTheme.danger,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${error.metodo ?? ''} ${error.ruta ?? ''}'.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              Text(
                formatDate(error.createdAt),
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppTheme.roseMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            error.mensaje,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppTheme.mint),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------------------
// Diálogos
// -------------------------------------------------------------------------
class _PlanDialog extends StatefulWidget {
  const _PlanDialog({required this.api, required this.tienda});

  final ApiService api;
  final AdminStore tienda;

  static Future<AdminStore?> show(
    BuildContext context, {
    required ApiService api,
    required AdminStore tienda,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<AdminStore>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: _PlanDialog(api: api, tienda: tienda),
      ),
    );
  }

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  static const List<String> _planes = <String>['pilot', 'monthly', 'annual'];
  static const List<String> _pagos = <String>['paid', 'pending', 'overdue'];

  late String _plan = widget.tienda.plan;
  late String _pago = widget.tienda.paymentStatus;
  late DateTime _vigencia =
      widget.tienda.paidUntil ?? DateTime.now().add(const Duration(days: 30));

  bool _guardando = false;
  String? _error;

  Future<void> _elegirFecha() async {
    final elegida = await showDatePicker(
      context: context,
      initialDate: _vigencia,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 3)),
    );
    if (elegida != null) {
      setState(() => _vigencia = elegida);
    }
  }

  Future<void> _guardar() async {
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final actualizada = await widget.api.cambiarPlanTienda(
        widget.tienda.id,
        plan: _plan,
        paymentStatus: _pago,
        paidUntil: _vigencia,
      );
      if (!mounted) return;
      Navigator.of(context).pop(actualizada);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo cambiar el plan.');
    } finally {
      if (mounted) setState(() => _guardando = false);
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
          maxWidth: 500,
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    GlassIcon(
                      icon: Icons.workspace_premium_outlined,
                      size: 52,
                      iconSize: 26,
                      color: AppTheme.sand,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Plan y pago',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.ivory,
                            ),
                          ),
                          Text(
                            widget.tienda.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.mint,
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
                const SizedBox(height: 16),
                Divider(color: AppTheme.glassBorder, height: 1),
                const SizedBox(height: 16),
                if (_error != null) ...[
                  GlassErrorBox(message: _error!),
                  const SizedBox(height: 12),
                ],
                _Etiqueta(texto: 'PLAN'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final plan in _planes)
                      _OpcionChip(
                        label: _planLabel(plan),
                        selected: _plan == plan,
                        onTap: () => setState(() => _plan = plan),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _Etiqueta(texto: 'ESTADO DE PAGO'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final pago in _pagos)
                      _OpcionChip(
                        label: _pagoLabel(pago),
                        selected: _pago == pago,
                        onTap: () => setState(() => _pago = pago),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _Etiqueta(texto: 'VIGENCIA'),
                const SizedBox(height: 8),
                GlassButton(
                  label: 'Pagado hasta: ${formatDate(_vigencia)}',
                  icon: Icons.event_rounded,
                  onPressed: _guardando ? null : _elegirFecha,
                ),
                const SizedBox(height: 18),
                GlassButton(
                  label: 'Guardar plan',
                  icon: Icons.save_outlined,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 17),
                  loading: _guardando,
                  onPressed: _guardando ? null : _guardar,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ResetDialog extends StatefulWidget {
  const _ResetDialog({required this.api, required this.tienda});

  final ApiService api;
  final AdminStore tienda;

  static Future<String?> show(
    BuildContext context, {
    required ApiService api,
    required AdminStore tienda,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: _ResetDialog(api: api, tienda: tienda),
      ),
    );
  }

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  final _password = TextEditingController();

  AdminStore? _detalle;
  bool _cargando = true;
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargarDetalle();
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  /// Consulta el detalle (queda auditado como acceso de soporte).
  Future<void> _cargarDetalle() async {
    try {
      final detalle = await widget.api.getAdminStoreDetalle(widget.tienda.id);
      if (!mounted) return;
      setState(() {
        _detalle = detalle;
        _cargando = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo consultar la tienda.';
        _cargando = false;
      });
    }
  }

  Future<void> _guardar() async {
    if (_password.text.trim().length < 6) {
      setState(() => _error = 'Usa al menos 6 caracteres.');
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final mensaje = await widget.api.restablecerAcceso(
        widget.tienda.id,
        nuevaPassword: _password.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(mensaje);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo restablecer el acceso.');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    GlassIcon(
                      icon: Icons.key_rounded,
                      size: 52,
                      iconSize: 26,
                      color: AppTheme.sand,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Restablecer acceso',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.ivory,
                            ),
                          ),
                          Text(
                            widget.tienda.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.mint,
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
                const SizedBox(height: 16),
                Divider(color: AppTheme.glassBorder, height: 1),
                const SizedBox(height: 16),
                if (_error != null) ...[
                  GlassErrorBox(message: _error!),
                  const SizedBox(height: 12),
                ],
                if (_cargando)
                  const SizedBox(
                    height: 80,
                    child: GlassLoading(message: 'Consultando tienda...'),
                  )
                else ...[
                  Text(
                    'Dueño: ${_detalle?.ownerUsername ?? 'sin cuenta'}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: AppTheme.ivory,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Esta consulta quedó registrada como acceso de soporte.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 14),
                  GlassTextField(
                    controller: _password,
                    hint: 'Nueva contraseña del dueño *',
                    icon: Icons.lock_outline_rounded,
                    autofocus: true,
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _guardar(),
                  ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Restablecer contraseña',
                    icon: Icons.key_rounded,
                    primary: true,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 17),
                    loading: _guardando,
                    onPressed: _guardando ? null : _guardar,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Etiqueta extends StatelessWidget {
  const _Etiqueta({required this.texto});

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

class _OpcionChip extends StatelessWidget {
  const _OpcionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.sand.withValues(alpha: 0.90)
                : const Color(0xCC1C3D42),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.glassBorder),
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
