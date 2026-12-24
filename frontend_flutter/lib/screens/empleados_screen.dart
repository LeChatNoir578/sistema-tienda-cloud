import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import 'package:flutter/rendering.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../models/empleado.dart';
import '../services/api_service.dart';
import '../services/empleados_cache.dart';
import '../theme/app_theme.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';

/// Mínimo de caracteres para la contraseña de un empleado.
const int kMinPasswordEmpleado = 8;

/// Valida la contraseña de un empleado/cajero antes de enviarla al backend.
String? validarPasswordEmpleado(String? valor) {
  final texto = valor ?? '';
  if (texto.length < kMinPasswordEmpleado ||
      texto.trim().length < kMinPasswordEmpleado) {
    return 'Usa al menos $kMinPasswordEmpleado caracteres';
  }
  return null;
}

/// Gestión de empleados (cajeros) de la tienda. Solo el dueño entra aquí.
class EmpleadosScreen extends StatefulWidget {
  const EmpleadosScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route() => instantRoute<void>(const EmpleadosScreen());

  @override
  State<EmpleadosScreen> createState() => _EmpleadosScreenState();
}

class _EmpleadosScreenState extends State<EmpleadosScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;
  final Set<String> _ocupados = <String>{};

  List<Empleado> _empleados = <Empleado>[];
  bool _cargando = true;
  bool _sinConexion = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _cargar();
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  String get _cacheStoreId {
    final id = (ApiConfig.storeId ?? '').trim();
    return id.isEmpty ? 'anon' : id;
  }

  String get _cacheMode => ApiConfig.businessMode;

  bool get _sesionActual {
    return _cacheStoreId == _storeIdCargado && _cacheMode == _modoCargado;
  }

  String _storeIdCargado = '';
  String _modoCargado = '';

  Future<void> _guardarCache(List<Empleado> lista) async {
    // Nunca escribir bajo la clave de otra sesión si cambió mientras tanto.
    if (!_sesionActual) return;
    await EmpleadosCache.guardar(
      storeId: _storeIdCargado,
      businessMode: _modoCargado,
      empleados: lista,
    );
  }

  /// Pide SIEMPRE la lista fresca al servidor. La caché local sólo se usa
  /// como respaldo si no hay conexión y pertenece a la tienda y giro activos.
  Future<void> _cargar() async {
    final storeId = _cacheStoreId;
    final modo = _cacheMode;
    _storeIdCargado = storeId;
    _modoCargado = modo;
    if (mounted) {
      setState(() {
        if (_empleados.isEmpty) _cargando = true;
        _error = null;
      });
    }
    try {
      final lista = await _api.getEmpleados();
      if (!mounted) return;
      if (!_sesionActual) return;
      await _guardarCache(lista);
      if (!mounted || !_sesionActual) return;
      setState(() {
        _empleados = lista;
        _cargando = false;
        _sinConexion = false;
      });
    } on ApiException catch (error) {
      await _usarCacheSiDisponible(storeId, modo, error.message);
    } catch (_) {
      await _usarCacheSiDisponible(
        storeId,
        modo,
        'No se pudo cargar la lista de empleados.',
      );
    }
  }

  Future<void> _usarCacheSiDisponible(
    String storeId,
    String modo,
    String mensajeError,
  ) async {
    final cache = await EmpleadosCache.leer(
      storeId: storeId,
      businessMode: modo,
    );
    if (!mounted || storeId != _cacheStoreId || modo != _cacheMode) return;
    setState(() {
      if (cache != null) {
        _empleados = cache;
        _sinConexion = true;
        _error = null;
      } else {
        _error = mensajeError;
      }
      _cargando = false;
    });
  }

  void _snack(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(AppSettings.traducirLibre(mensaje))),
      );
  }

  Future<void> _agregar() async {
    final creado = await _EmpleadoFormDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || creado == null) return;
    setState(() => _empleados = [..._empleados, creado]);
    await _guardarCache(_empleados);
    _snack('${creado.nombre} agregado como cajero.');
  }

  Future<void> _cambiarActivo(Empleado empleado, bool activo) async {
    if (_ocupados.contains(empleado.id)) return;
    setState(() => _ocupados.add(empleado.id));
    try {
      final actualizado = await _api.actualizarEmpleado(
        empleado.id,
        activo: activo,
      );
      if (!mounted) return;
      setState(() {
        final index = _empleados.indexWhere((e) => e.id == empleado.id);
        if (index >= 0) _empleados[index] = actualizado;
      });
      await _guardarCache(_empleados);
      _snack(
        activo
            ? '${empleado.nombre} activado.'
            : '${empleado.nombre} desactivado: no podrá entrar.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) setState(() => _ocupados.remove(empleado.id));
    }
  }

  Future<void> _cambiarPassword(Empleado empleado) async {
    final nueva = await _PasswordDialog.show(context, nombre: empleado.nombre);
    if (!mounted || nueva == null) return;
    try {
      await _api.actualizarEmpleado(empleado.id, password: nueva);
      _snack('Contraseña de ${empleado.nombre} actualizada.');
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _eliminar(Empleado empleado) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Eliminar empleado?'),
        content: Text(
          'Se borrará la cuenta de ${empleado.nombre} (${empleado.usuario}).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Sí, borrar',
              style: TextStyle(color: AppTheme.terracottaLight),
            ),
          ),
        ],
      ),
    );
    if (confirmar != true) return;
    try {
      final mensaje = await _api.eliminarEmpleado(empleado.id);
      if (!mounted) return;
      setState(
        () =>
            _empleados = _empleados.where((e) => e.id != empleado.id).toList(),
      );
      await _guardarCache(_empleados);
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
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
                const SizedBox(height: 12),
                GlassButton(
                  label: '+ Agregar Empleado',
                  icon: Icons.person_add_alt_1_rounded,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  onPressed: _agregar,
                ),
                const SizedBox(height: 12),
                Expanded(child: _buildLista()),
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
          const GlassIcon(
            icon: Icons.badge_outlined,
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
                  'Empleados',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.ivory,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Cajeros de tu tienda y su acceso',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Actualizar',
            onPressed: _cargando ? null : _cargar,
          ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Volver',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _buildLista() {
    if (_cargando) {
      return const GlassLoading(message: 'Cargando empleados...');
    }
    if (_error != null && _empleados.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _error!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargar,
          ),
        ),
      );
    }
    if (_empleados.isEmpty) {
      return const GlassEmptyState(
        icon: Icons.badge_outlined,
        title: 'Sin empleados',
        message: 'Agrega un cajero para que pueda cobrar en tu tienda.',
      );
    }

    final lista = ListView.builder(
      key: const PageStorageKey<String>('empleados_list'),
      addAutomaticKeepAlives: false,
      scrollCacheExtent: const ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _empleados.length,
      itemBuilder: (context, index) {
        final empleado = _empleados[index];
        return Padding(
          key: ValueKey(empleado.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _EmpleadoCard(
            empleado: empleado,
            ocupado: _ocupados.contains(empleado.id),
            onActivo: (v) => _cambiarActivo(empleado, v),
            onPassword: () => _cambiarPassword(empleado),
            onEliminar: () => _eliminar(empleado),
          ),
        );
      },
    );

    if (!_sinConexion) return lista;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassContainer(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          borderRadius: 12,
          blur: 0,
          showShadow: false,
          child: Row(
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                size: 17,
                color: AppTheme.sand,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppSettings.traducirLibre(
                    'Sin conexión · mostrando empleados guardados de este giro.',
                  ),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.sand,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(child: lista),
      ],
    );
  }
}

class _EmpleadoCard extends StatelessWidget {
  const _EmpleadoCard({
    required this.empleado,
    required this.ocupado,
    required this.onActivo,
    required this.onPassword,
    required this.onEliminar,
  });

  final Empleado empleado;
  final bool ocupado;
  final ValueChanged<bool> onActivo;
  final VoidCallback onPassword;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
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
              const Icon(
                Icons.person_outline_rounded,
                size: 30,
                color: AppTheme.sand,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      empleado.nombre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    Text(
                      '@${empleado.usuario}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.mint,
                      ),
                    ),
                  ],
                ),
              ),
              if (empleado.esDueno)
                const GlassChip(
                  label: 'Dueño',
                  icon: Icons.shield_outlined,
                  color: AppTheme.sand,
                  textColor: AppTheme.sand,
                  fontSize: 11,
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: empleado.activo,
                      activeThumbColor: AppTheme.sand,
                      activeTrackColor: AppTheme.sand.withValues(alpha: 0.45),
                      onChanged: ocupado ? null : onActivo,
                    ),
                    Text(
                      empleado.activo ? 'Activo' : 'Inactivo',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: empleado.activo ? AppTheme.sand : AppTheme.mint,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (!empleado.esDueno) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: 'Cambiar contraseña',
                    icon: Icons.lock_reset_rounded,
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    onPressed: onPassword,
                  ),
                ),
                const SizedBox(width: 10),
                GlassIconButton(
                  icon: Icons.delete_outline_rounded,
                  size: 40,
                  iconSize: 20,
                  color: AppTheme.terracottaLight,
                  tooltip: 'Eliminar empleado',
                  onPressed: onEliminar,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Alta de un cajero: nombre, usuario corto y contraseña/PIN.
class _EmpleadoFormDialog extends StatefulWidget {
  const _EmpleadoFormDialog({required this.api});

  final ApiService api;

  static Future<Empleado?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<Empleado>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: _EmpleadoFormDialog(api: api),
      ),
    );
  }

  @override
  State<_EmpleadoFormDialog> createState() => _EmpleadoFormDialogState();
}

class _EmpleadoFormDialogState extends State<_EmpleadoFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _usuario = TextEditingController();
  final _password = TextEditingController();

  bool _ver = false;
  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _nombre.dispose();
    _usuario.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final creado = await widget.api.crearEmpleado(
        nombre: _nombre.text,
        usuario: _usuario.text,
        password: _password.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(creado);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo crear el empleado.');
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
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const GlassIcon(
                        icon: Icons.person_add_alt_1_rounded,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Text(
                          'Agregar empleado',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: AppTheme.ivory,
                          ),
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
                    const SizedBox(height: 14),
                  ],
                  GlassTextField(
                    controller: _nombre,
                    hint: 'Nombre (ej. Ana) *',
                    icon: Icons.person_outline_rounded,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    validator: (v) =>
                        (v ?? '').trim().isEmpty ? 'Escribe el nombre' : null,
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _usuario,
                    hint: 'Usuario corto (ej. ana_caja) *',
                    icon: Icons.alternate_email_rounded,
                    textInputAction: TextInputAction.next,
                    validator: (v) {
                      final texto = (v ?? '').trim();
                      if (texto.length < 3) return 'Usa al menos 3 caracteres';
                      if (texto.contains(' ')) return 'Sin espacios';
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _password,
                    hint: 'Contraseña (mínimo 8 caracteres) *',
                    icon: Icons.lock_outline_rounded,
                    obscureText: !_ver,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _guardar(),
                    validator: validarPasswordEmpleado,
                    suffix: GlassIconButton(
                      icon: _ver
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      size: 34,
                      iconSize: 17,
                      tooltip: _ver ? 'Ocultar' : 'Mostrar',
                      onPressed: () => setState(() => _ver = !_ver),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'El cajero podrá cobrar, buscar productos y anotar fiado, '
                    'pero no ver cortes, respaldos ni gestionar empleados.',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      color: AppTheme.roseMuted,
                    ),
                  ),
                  const SizedBox(height: 18),
                  GlassButton(
                    label: 'Guardar empleado',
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
      ),
    );
  }
}

/// Cambio rápido de contraseña/PIN de un empleado.
class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.nombre});

  final String nombre;

  static Future<String?> show(BuildContext context, {required String nombre}) {
    return showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(nombre: nombre),
    );
  }

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _guardar() {
    final valor = _password.text;
    final error = validarPasswordEmpleado(valor);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(valor);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text('Nueva contraseña de ${widget.nombre}'),
      content: TextField(
        controller: _password,
        autofocus: true,
        obscureText: true,
        keyboardType: TextInputType.text,
        decoration: InputDecoration(
          hintText: 'Contraseña (mínimo 8 caracteres)',
          errorText: _error,
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _guardar(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        TextButton(onPressed: _guardar, child: const Text('Guardar')),
      ],
    );
  }
}
