import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/backup_dialog.dart';
import '../dialogs/onboarding_dialog.dart';
import '../dialogs/pricing_settings_dialog.dart';
import '../dialogs/subscription_modal.dart';
import '../models/ganado.dart';
import '../models/cuenta.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../services/assistant_bridge.dart';
import '../theme/app_theme.dart';
import '../utils/cambiar_modo.dart';
import '../utils/edad.dart';
import '../utils/foto_picker.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/animal_foto.dart';
import '../widgets/arbol_ganado.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/mode_banners.dart';
import '../widgets/version_badge.dart';
import 'dashboard_screen.dart';
import 'empleados_screen.dart';
import 'food_screen.dart';
import 'hardware_screen.dart';
import 'proveedores_screen.dart';
import 'supplier_note_creator_screen.dart';
import 'login_screen.dart';

/// Modo Ganado / Rancho: animales con genealogía y almacén de pastura.
class RanchoScreen extends StatefulWidget {
  const RanchoScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route() => instantRoute<void>(const RanchoScreen());

  @override
  State<RanchoScreen> createState() => _RanchoScreenState();
}

class _RanchoScreenState extends State<RanchoScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.dashboardFallback;

  int _seccion = 0; // 0 Ganado · 1 Pastura
  String? _especie;
  bool _vendidos = false;

  List<Animal> _animales = <Animal>[];
  List<Animal> _animalesRancho = <Animal>[];
  List<Insumo> _insumos = <Insumo>[];
  List<Animal> _ventas = <Animal>[];
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    unawaited(_api.refrescarSuscripcionEnSilencio());
    _cargar();

    // Burbuja de IA: registra el contexto del rancho para que aparezca.
    AssistantBridge.instance.registrar(
      this,
      AssistantContexto(
        cuenta: _cuentaAsistente,
        catalogo: () => const <Producto>[],
        api: _api,
        refrescar: () {
          if (mounted) setState(() {});
        },
        modo: 'ganado',
        ejecutarGanado: _ejecutarAsistenteGanado,
      ),
    );
  }

  final Cuenta _cuentaAsistente = Cuenta();

  @override
  void dispose() {
    AssistantBridge.instance.desregistrar(this);
    _api.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    if (mounted) {
      setState(() {
        if (_animales.isEmpty && _insumos.isEmpty) _cargando = true;
        _error = null;
      });
    }
    try {
      // Una sola carga del rancho: la lista completa alimenta también los
      // selectores de madre/padre sin depender del filtro visible.
      final todos = await _api.getAnimales();
      final insumos = await _api.getInsumos();
      if (!mounted) return;
      setState(() {
        _animalesRancho = todos;
        _ventas = todos.where((a) => a.vendido).toList();
        _animales = todos.where((a) {
          if (_vendidos ? !a.vendido : a.estado != 'active') return false;
          return _especie == null || a.especie == _especie;
        }).toList();
        _insumos = insumos;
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
        _error = 'No se pudo cargar el rancho. Revisa tu internet.';
        _cargando = false;
      });
    }
  }

  void _snack(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  // ------------------------------ Asistente IA ------------------------------
  Future<String> _ejecutarAsistenteGanado(String texto) async {
    final datos = await _api.parseGanado(texto);
    final accion = (datos['action'] ?? 'unknown').toString();
    final animalJson = datos['animal'] is Map
        ? Map<String, dynamic>.from(datos['animal'] as Map)
        : <String, dynamic>{};
    final supplyJson = datos['supply'] is Map
        ? Map<String, dynamic>.from(datos['supply'] as Map)
        : <String, dynamic>{};

    switch (accion) {
      case 'create_animal':
        final madre =
            _animalPorId(animalJson['mother_id']) ??
            _animalPorNombre({
              'tag_id': animalJson['mother_name_or_tag'],
              'species': animalJson['species'],
            }, sexoPreferido: 'female');
        final padre =
            _animalPorId(animalJson['father_id']) ??
            _animalPorNombre({
              'tag_id': animalJson['father_name_or_tag'],
              'species': animalJson['species'],
            }, sexoPreferido: 'male');
        // La burbuja abre el formulario con lo detectado y los padres ya
        // preseleccionados para que el usuario confirme antes de guardar.
        await _abrirFormulario(
          madre: madre,
          padre: padre,
          borrador: animalJson,
        );
        return 'Revisa el animal detectado y toca Guardar animal.';
      case 'update_animal':
        final animal = _animalPorNombre(animalJson);
        if (animal == null) return 'No encontré ese animal.';
        final actualizado = await _api.actualizarAnimal(animal.id, {
          'weight_kg': ?(animalJson['weight_kg'] as num?)?.toDouble(),
          'breed': ?animalJson['breed']?.toString(),
          'notes': ?animalJson['notes']?.toString(),
          'sex': ?animalJson['sex']?.toString(),
        });
        if (mounted) {
          setState(() {
            final i = _animales.indexWhere((a) => a.id == actualizado.id);
            if (i >= 0) _animales[i] = actualizado;
            final j = _animalesRancho.indexWhere((a) => a.id == actualizado.id);
            if (j >= 0) _animalesRancho[j] = actualizado;
          });
        }
        return '${actualizado.nombreCorto} actualizado.';
      case 'sell_animal':
        final animal = _animalPorNombre(animalJson);
        if (animal == null) return 'No encontré ese animal.';
        await _api.venderAnimal(
          animal.id,
          precio: (animalJson['sale_price'] as num?)?.toDouble(),
        );
        await _cargar();
        return '${animal.nombreCorto} vendido.';
      case 'update_supply':
        final nombre = (supplyJson['name'] ?? '').toString().trim();
        final delta = (supplyJson['delta'] as num?)?.toDouble() ?? 0;
        final unidad = supplyJson['unit']?.toString();
        if (nombre.isEmpty || delta == 0) return 'No entendí el insumo.';
        final insumo = _insumoPorNombre(_insumos, nombre);
        if (insumo == null) {
          if (delta <= 0) return 'No encontré el insumo $nombre.';
          final creado = await _api.crearInsumo({
            'name': nombre,
            'category': 'Pastura',
            'quantity': delta,
            'unit': unidad ?? 'pza',
            'min_stock': 0,
          });
          if (mounted) setState(() => _insumos.add(creado));
          return 'Insumo $nombre registrado.';
        }
        final actualizado = await _api.actualizarInsumo(insumo.id, {
          'delta': delta,
          'unit': ?unidad,
        });
        if (mounted) {
          setState(() {
            final i = _insumos.indexWhere((x) => x.id == actualizado.id);
            if (i >= 0) _insumos[i] = actualizado;
          });
        }
        return 'Insumo $nombre ${delta > 0 ? 'surtido' : 'usado'}.';
    }
    return 'No entendí el comando.';
  }

  Animal? _animalPorId(dynamic id) {
    final texto = (id ?? '').toString();
    if (texto.isEmpty) return null;
    for (final a in _animalesRancho) {
      if (a.id == texto) return a;
    }
    return null;
  }

  Animal? _animalPorNombre(
    Map<String, dynamic> datos, {
    String? sexoPreferido,
  }) {
    final tag = (datos['tag_id'] ?? '').toString().toLowerCase();
    final especie = (datos['species'] ?? '').toString().toLowerCase();
    final raza = (datos['breed'] ?? '').toString().toLowerCase();
    bool compatible(Animal a) {
      if (sexoPreferido == null) return true;
      final sexo = a.sexo;
      return sexo == 'unknown' || sexo == sexoPreferido;
    }

    final candidatos = _animalesRancho.where(compatible).toList();
    for (final a in candidatos) {
      final campos = [
        (a.tagId ?? '').toLowerCase(),
        a.especie.toLowerCase(),
        a.raza.toLowerCase(),
      ].join(' ');
      if (tag.isNotEmpty && campos.contains(tag)) return a;
    }
    for (final a in candidatos) {
      final campos = [
        (a.tagId ?? '').toLowerCase(),
        a.especie.toLowerCase(),
        a.raza.toLowerCase(),
      ].join(' ');
      if ((especie.isNotEmpty && campos.contains(especie)) ||
          (raza.isNotEmpty && campos.contains(raza))) {
        return a;
      }
    }
    return null;
  }

  Insumo? _insumoPorNombre(List<Insumo> insumos, String consulta) {
    final q = consulta.toLowerCase();
    for (final insumo in insumos) {
      final nombre = insumo.nombre.toLowerCase();
      if (nombre == q || nombre.contains(q) || q.contains(nombre)) {
        return insumo;
      }
    }
    return null;
  }

  // ------------------------------ Ajustes ------------------------------
  Future<void> _cerrarSesion() async {
    await ApiConfig.clearSession();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushAndRemoveUntil(LoginScreen.route(), (route) => false);
  }

  // ------------------------------ Animales ------------------------------
  Future<void> _abrirFormulario({
    Animal? animal,
    Animal? madre,
    Animal? padre,
    Map<String, dynamic>? borrador,
  }) async {
    final guardado = await _AnimalFormDialog.show(
      context,
      api: _api,
      animal: animal,
      animales: _animalesRancho,
      madreSugerida: madre,
      padreSugerido: padre,
      borrador: borrador,
    );
    if (!mounted || guardado == null) return;
    setState(() {
      final enRancho = _animalesRancho.indexWhere((a) => a.id == guardado.id);
      if (enRancho >= 0) {
        _animalesRancho[enRancho] = guardado;
      } else {
        _animalesRancho.insert(0, guardado);
      }

      final visible = _animales.indexWhere((a) => a.id == guardado.id);
      final coincide = _animalesVisibles(guardado);
      if (visible >= 0 && !coincide) {
        _animales.removeAt(visible);
      } else if (visible >= 0) {
        _animales[visible] = guardado;
      } else if (coincide) {
        _animales.insert(0, guardado);
      }

      final enVentas = _ventas.indexWhere((a) => a.id == guardado.id);
      if (guardado.vendido && enVentas < 0) {
        _ventas.insert(0, guardado);
      } else if (guardado.vendido) {
        _ventas[enVentas] = guardado;
      } else if (enVentas >= 0) {
        _ventas.removeAt(enVentas);
      }
    });
  }

  bool _animalesVisibles(Animal a) {
    if (_vendidos ? !a.vendido : a.estado != 'active') return false;
    return _especie == null || a.especie == _especie;
  }

  Future<void> _abrirFamilia(Animal animal) async {
    await _FamiliaDialog.show(
      context,
      api: _api,
      animal: animal,
      onRegistrarCria: (madre, padre) =>
          _abrirFormulario(madre: madre, padre: padre),
      onEditar: (animal) => _abrirFormulario(animal: animal),
    );
    if (mounted) await _cargar();
  }

  Future<void> _vender(Animal animal) async {
    final precio = await _VenderDialog.show(context, animal: animal);
    if (!mounted || precio == null) return;
    try {
      await _api.venderAnimal(animal.id, precio: precio);
      if (!mounted) return;
      _snack('${animal.nombreCorto} vendido.');
      await _cargar();
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _eliminarAnimal(Animal animal) async {
    final confirmar = await _confirmar(
      '¿Borrar este animal?',
      'Se eliminará ${animal.nombreCorto} del rancho.',
    );
    if (!confirmar) return;
    try {
      final mensaje = await _api.eliminarAnimal(animal.id);
      if (!mounted) return;
      setState(() {
        _animales.removeWhere((a) => a.id == animal.id);
        _animalesRancho.removeWhere((a) => a.id == animal.id);
        _ventas.removeWhere((a) => a.id == animal.id);
      });
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  // ------------------------------ Insumos ------------------------------
  Future<void> _abrirInsumo({Insumo? insumo}) async {
    final guardado = await _InsumoFormDialog.show(
      context,
      api: _api,
      insumo: insumo,
    );
    if (!mounted || guardado == null) return;
    setState(() {
      final index = _insumos.indexWhere((i) => i.id == guardado.id);
      if (index >= 0) {
        _insumos[index] = guardado;
      } else {
        _insumos.add(guardado);
        _insumos.sort((a, b) => a.nombre.compareTo(b.nombre));
      }
    });
  }

  Future<void> _ajustarInsumo(Insumo insumo, double delta) async {
    try {
      final actualizado = await _api.actualizarInsumo(insumo.id, {
        'delta': delta,
      });
      if (!mounted) return;
      setState(() {
        final index = _insumos.indexWhere((i) => i.id == insumo.id);
        if (index >= 0) _insumos[index] = actualizado;
      });
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _eliminarInsumo(Insumo insumo) async {
    final confirmar = await _confirmar('¿Borrar este insumo?', insumo.nombre);
    if (!confirmar) return;
    try {
      final mensaje = await _api.eliminarInsumo(insumo.id);
      if (!mounted) return;
      setState(() => _insumos.removeWhere((i) => i.id == insumo.id));
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<bool> _confirmar(String titulo, String detalle) async {
    final resultado = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: Text(titulo),
        content: Text(detalle),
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
    return resultado ?? false;
  }

  // ------------------------------ Build ------------------------------
  /// Sale de la vista previa y abre la pantalla del giro real.
  Future<void> _volverANegocioReal() async {
    final real = ApiConfig.businessMode;
    await ApiConfig.setPreviewBusinessMode(null);
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(switch (real) {
      'food' => FoodScreen.route(),
      'livestock' => RanchoScreen.route(),
      'hardware' => HardwareScreen.route(),
      _ => DashboardScreen.route(),
    }, (route) => false);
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
                ModeBanners(onVolver: _volverANegocioReal, api: _api),
                _buildTopBar(),
                const SizedBox(height: 10),
                _buildSelector(),
                const SizedBox(height: 10),
                Expanded(
                  child: _cargando
                      ? const GlassLoading(message: 'Cargando el rancho...')
                      : _error != null && _animales.isEmpty && _insumos.isEmpty
                      ? GlassEmptyState(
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
                        )
                      : _seccion == 2
                      ? _buildVentas()
                      : _seccion == 0
                      ? _buildGanado()
                      : _buildPastura(),
                ),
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
      blur: 0,
      child: Row(
        children: [
          GlassIcon(
            icon: Icons.pets_rounded,
            size: 44,
            iconSize: 22,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${ApiConfig.nombreVisible} · Ganado',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: AppTheme.ivory,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  ApiConfig.isOwner
                      ? 'Dueño'
                      : 'Cajero: ${ApiConfig.employeeName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Ajustes',
            color: const Color(0xF21C3D42),
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppTheme.glassBorder),
            ),
            onSelected: (valor) async {
              switch (valor) {
                case 'modo':
                  final modo = await cambiarModoNegocio(context, _api);
                  if (!mounted || modo == null) return;
                  if (modo == 'food') {
                    Navigator.of(context).pushReplacement(FoodScreen.route());
                  } else if (modo == 'hardware') {
                    Navigator.of(
                      context,
                    ).pushReplacement(HardwareScreen.route());
                  } else if (modo == 'retail') {
                    Navigator.of(
                      context,
                    ).pushReplacement(DashboardScreen.route());
                  }
                case 'empleados':
                  await Navigator.of(context).push(EmpleadosScreen.route());
                case 'plan':
                  await SubscriptionModal.show(context, api: _api);
                case 'margen':
                  final guardado = await PricingSettingsDialog.show(
                    context,
                    api: _api,
                  );
                  if (guardado == true) {
                    _snack('Margen de precios actualizado.');
                  }
                case 'respaldo':
                  await BackupDialog.show(context, api: _api, theme: _theme);
                case 'proveedores':
                  await Navigator.of(context).push(ProveedoresScreen.route());
                case 'nota_proveedor':
                  await Navigator.of(
                    context,
                  ).push(SupplierNoteCreatorScreen.route(api: _api));
                case 'guia':
                  await OnboardingDialog.show(context);
                case 'salir':
                  await _cerrarSesion();
              }
            },
            itemBuilder: (context) => [
              if (ApiConfig.isSuperAdmin)
                PopupMenuItem<String>(
                  value: 'modo',
                  height: 46,
                  child: Row(
                    children: [
                      Icon(
                        Icons.swap_horiz_rounded,
                        size: 18,
                        color: AppTheme.accentForMode(
                          ApiConfig.effectiveBusinessMode,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Tipo de negocio: ${modoNombre(ApiConfig.effectiveBusinessMode)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.accentForMode(
                              ApiConfig.effectiveBusinessMode,
                            ),
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: AppTheme.sand,
                      ),
                    ],
                  ),
                )
              else
                PopupMenuItem<String>(
                  enabled: false,
                  height: 44,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: AppTheme.mint,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Tipo de negocio: ${modoNombre(ApiConfig.effectiveBusinessMode)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.mint,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (ApiConfig.isOwner && ApiConfig.empleadosDisponibles)
                _ajuste('empleados', Icons.badge_outlined, 'Empleados'),
              if (ApiConfig.isOwner)
                _ajuste(
                  'plan',
                  Icons.workspace_premium_outlined,
                  'Plan y Suscripción',
                ),
              if (ApiConfig.isOwner)
                _ajuste('margen', Icons.percent_rounded, 'Margen de precios'),
              if (ApiConfig.isOwner)
                _ajuste('respaldo', Icons.backup_outlined, 'Respaldo de datos'),
              if (ApiConfig.proveedoresDisponibles)
                _ajuste(
                  'proveedores',
                  Icons.local_shipping_outlined,
                  'Proveedores',
                ),
              _ajuste(
                'nota_proveedor',
                Icons.note_add_outlined,
                'Generar Nota de Proveedor',
              ),
              _ajuste('guia', Icons.help_outline_rounded, 'Ver guía rápida'),
              _ajuste('salir', Icons.logout_rounded, 'Cerrar sesión'),
              appVersionMenuItem(),
            ],
            child: GlassIcon(
              icon: Icons.settings_outlined,
              size: 44,
              iconSize: 22,
              color: AppTheme.sand,
            ),
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _ajuste(String valor, IconData icono, String texto) {
    return PopupMenuItem<String>(
      value: valor,
      height: 46,
      child: Row(
        children: [
          Icon(icono, size: 19, color: AppTheme.sand),
          const SizedBox(width: 10),
          Expanded(child: Text(texto, style: const TextStyle(fontSize: 14.5))),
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
            child: _Tab(
              label: 'Ganado',
              icon: Icons.pets_rounded,
              selected: _seccion == 0,
              onTap: () => setState(() => _seccion = 0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _Tab(
              label: 'Pastura',
              icon: Icons.inventory_2_outlined,
              selected: _seccion == 1,
              onTap: () => setState(() => _seccion = 1),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _Tab(
              label: 'Ventas',
              icon: Icons.sell_outlined,
              selected: _seccion == 2,
              onTap: () => setState(() => _seccion = 2),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------ Ganado ------------------------------
  Widget _buildGanado() {
    // Un solo mapa por build: evita recorrer la lista por cada tarjeta.
    final nombres = <String, String>{
      for (final a in _animalesRancho) a.id: a.nombreCorto,
    };
    const especies = <(String?, String)>[
      (null, 'Todos'),
      ('Borrego', 'Borregos'),
      ('Vaca', 'Vacas'),
      ('Chivo', 'Chivos'),
      ('Caballo', 'Caballos'),
      ('Otro', 'Otros'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (valor, label) in especies)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _Chip(
                    label: label,
                    selected: _especie == valor,
                    onTap: () {
                      setState(() => _especie = valor);
                      _cargar();
                    },
                  ),
                ),
              _Chip(
                label: _vendidos ? 'Vendidos / Finalizados' : 'Activos',
                selected: _vendidos,
                icon: _vendidos
                    ? Icons.inventory_2_outlined
                    : Icons.check_circle_outline_rounded,
                onTap: () {
                  setState(() => _vendidos = !_vendidos);
                  _cargar();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        GlassButton(
          label: '+ Nuevo animal',
          icon: Icons.add_rounded,
          filled: true,
          tint: AppTheme.accentActual,
          foreground: AppTheme.onAccentActual,
          fontSize: 15.5,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: () => _abrirFormulario(),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _animales.isEmpty
              ? GlassEmptyState(
                  icon: Icons.pets_outlined,
                  title: 'Aún no hay animales',
                  message:
                      'Toca "+ Nuevo animal" para registrar el primero: foto, peso, edad y sus crías.',
                  action: SizedBox(
                    width: 210,
                    child: GlassButton(
                      label: 'Nuevo animal',
                      icon: Icons.add_rounded,
                      onPressed: () => _abrirFormulario(),
                    ),
                  ),
                )
              : ListView.builder(
                  key: PageStorageKey<String>(
                    'rancho_${_especie ?? 'todos'}_$_vendidos',
                  ),
                  addAutomaticKeepAlives: false,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _animales.length,
                  itemBuilder: (context, index) {
                    final animal = _animales[index];
                    return Padding(
                      key: ValueKey(animal.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _AnimalCard(
                        animal: animal,
                        nombreDe: (id) => id == null ? null : nombres[id],
                        onRegistrarCria: () => _abrirFormulario(
                          madre: animal.sexo == 'female' ? animal : null,
                          padre: animal.sexo == 'male' ? animal : null,
                        ),
                        onEditar: () => _abrirFormulario(animal: animal),
                        onVender: animal.vendido ? null : () => _vender(animal),
                        onFamilia: () => _abrirFamilia(animal),
                        onEliminar: () => _eliminarAnimal(animal),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ------------------------------ Pastura ------------------------------
  Future<void> _registrarVenta() async {
    final vendido = await _VentaDialog.show(context, api: _api);
    if (!mounted || vendido == null) return;
    _snack('${vendido.nombreCorto} vendido.');
    await _cargar();
  }

  Widget _buildVentas() {
    final total = _ventas.fold<double>(
      0,
      (suma, a) => suma + (a.precioVenta ?? 0),
    );
    final ahora = DateTime.now();
    final delMes = _ventas
        .where(
          (a) =>
              a.vendidoEn != null &&
              a.vendidoEn!.year == ahora.year &&
              a.vendidoEn!.month == ahora.month,
        )
        .fold<double>(0, (suma, a) => suma + (a.precioVenta ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassContainer(
          padding: const EdgeInsets.all(14),
          borderRadius: 16,
          blur: 0,
          showShadow: false,
          borderColor: AppTheme.glassBorder,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'TOTAL VENDIDO',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: AppTheme.mint.withValues(alpha: 0.85),
                ),
              ),
              Text(
                formatMoney(total),
                style: TextStyle(
                  fontSize: 30,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: AppTheme.sand,
                ),
              ),
              Text(
                '${_ventas.length} animales vendidos · este mes ${formatMoney(delMes)}',
                style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        GlassButton(
          label: '+ Registrar venta',
          icon: Icons.sell_outlined,
          filled: true,
          tint: AppTheme.accentActual,
          foreground: AppTheme.onAccentActual,
          fontSize: 15,
          padding: const EdgeInsets.symmetric(vertical: 13),
          onPressed: _registrarVenta,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _ventas.isEmpty
              ? const GlassEmptyState(
                  icon: Icons.sell_outlined,
                  title: 'Sin ventas registradas',
                  message:
                      'Cuando vendas un animal aparecerá aquí con su precio y comprador.',
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('rancho_ventas'),
                  addAutomaticKeepAlives: false,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _ventas.length,
                  itemBuilder: (context, index) {
                    final animal = _ventas[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GlassContainer(
                        padding: const EdgeInsets.all(12),
                        borderRadius: 14,
                        blur: 0,
                        showShadow: false,
                        borderColor: AppTheme.glassBorder,
                        child: Row(
                          children: [
                            Icon(
                              Icons.sell_outlined,
                              size: 22,
                              color: AppTheme.sand,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${animal.nombreCorto} · ${animal.especie}'
                                    '${animal.raza.isEmpty ? '' : ' / ${animal.raza}'}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.ivory,
                                    ),
                                  ),
                                  Text(
                                    [
                                      '${animal.pesoKg.toStringAsFixed(1)} kg',
                                      if (animal.vendidoEn != null)
                                        formatDate(animal.vendidoEn),
                                      if ((animal.comprador ?? '').isNotEmpty)
                                        animal.comprador!,
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.mint,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              formatMoney(animal.precioVenta ?? 0),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.sand,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPastura() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassButton(
          label: '+ Nuevo insumo',
          icon: Icons.add_rounded,
          filled: true,
          tint: AppTheme.accentActual,
          foreground: AppTheme.onAccentActual,
          fontSize: 15.5,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: () => _abrirInsumo(),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _insumos.isEmpty
              ? GlassEmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: 'Sin pastura ni alimento',
                  message:
                      'Registra pacas, bultos, medicamentos o herramientas para llevar el control.',
                  action: SizedBox(
                    width: 210,
                    child: GlassButton(
                      label: 'Nuevo insumo',
                      icon: Icons.add_rounded,
                      onPressed: () => _abrirInsumo(),
                    ),
                  ),
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('rancho_insumos'),
                  addAutomaticKeepAlives: false,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _insumos.length,
                  itemBuilder: (context, index) {
                    final insumo = _insumos[index];
                    return Padding(
                      key: ValueKey(insumo.id),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _InsumoCard(
                        insumo: insumo,
                        onSurtir: () => _ajustarInsumo(insumo, 1),
                        onUsar: insumo.cantidad <= 0
                            ? null
                            : () => _ajustarInsumo(insumo, -1),
                        onEditar: () => _abrirInsumo(insumo: insumo),
                        onEliminar: () => _eliminarInsumo(insumo),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// =========================================================================
// Widgets
// =========================================================================

class _Tab extends StatelessWidget {
  const _Tab({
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
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? AppTheme.accentActual : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? AppTheme.onAccentActual : AppTheme.sand,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? AppTheme.onAccentActual : AppTheme.ivory,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppTheme.sand : const Color(0xCC334B51),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? AppTheme.sand : AppTheme.glassBorder,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 14,
                  color: selected ? AppTheme.velvetBlack : AppTheme.sand,
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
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

class _AnimalCard extends StatelessWidget {
  const _AnimalCard({
    required this.animal,
    required this.onEditar,
    required this.onVender,
    required this.onFamilia,
    required this.onEliminar,
    required this.onRegistrarCria,
    this.nombreDe,
  });

  final Animal animal;
  final VoidCallback onRegistrarCria;
  final String? Function(String? id)? nombreDe;
  final VoidCallback onEditar;
  final VoidCallback? onVender;
  final VoidCallback onFamilia;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
    final hasta = animal.vendido ? animal.vendidoEn : null;
    final edad = animal.nacimiento == null
        ? ''
        : edadTexto(animal.nacimiento!, hasta: hasta);

    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 18,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: const LinearGradient(
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimalFoto(foto: animal.fotoBase64),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${animal.especie}${animal.raza.isEmpty ? '' : ' · ${animal.raza}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    Text(
                      animal.nombreCorto,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.mint,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        GlassChip(
                          label: switch (animal.sexo) {
                            'female' => 'Hembra',
                            'male' => 'Macho',
                            _ => 'Sin definir',
                          },
                          icon: animal.sexo == 'female'
                              ? Icons.female_rounded
                              : animal.sexo == 'male'
                              ? Icons.male_rounded
                              : Icons.help_outline_rounded,
                          color: AppTheme.mint,
                          textColor: AppTheme.mint,
                          fontSize: 10.5,
                        ),
                        GlassChip(
                          label: '${animal.pesoKg.toStringAsFixed(1)} kg',
                          icon: Icons.scale_outlined,
                          color: AppTheme.sand,
                          textColor: AppTheme.sand,
                          fontSize: 10.5,
                        ),
                        if (edad.isNotEmpty)
                          GlassChip(
                            label: edad,
                            icon: Icons.cake_outlined,
                            color: AppTheme.mint,
                            textColor: AppTheme.mint,
                            fontSize: 10.5,
                          ),
                        if (animal.crias > 0)
                          GlassChip(
                            label:
                                '${animal.crias} ${animal.crias == 1 ? 'cría' : 'crías'}',
                            icon: Icons.child_care_rounded,
                            color: AppTheme.sand,
                            textColor: AppTheme.sand,
                            fontSize: 10.5,
                          ),
                        if (animal.vendido)
                          const GlassChip(
                            label: 'FINALIZADO',
                            icon: Icons.check_circle_outline_rounded,
                            color: AppTheme.terracottaLight,
                            textColor: AppTheme.terracottaLight,
                            fontSize: 10.5,
                          ),
                      ],
                    ),
                    if (animal.madreId != null || animal.padreId != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (animal.madreId != null)
                            'Madre: ${nombreDe?.call(animal.madreId) ?? 'registrada'}',
                          if (animal.padreId != null)
                            'Padre: ${nombreDe?.call(animal.padreId) ?? 'registrado'}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppTheme.mint,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.roseMuted,
                tooltip: 'Borrar animal',
                onPressed: onEliminar,
              ),
            ],
          ),
          if (animal.vendido && animal.precioVenta != null) ...[
            const SizedBox(height: 6),
            Text(
              'Vendido en ${formatMoney(animal.precioVenta!)}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppTheme.sand,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: 'Ver familia / crías',
                  icon: Icons.account_tree_outlined,
                  filled: true,
                  tint: AppTheme.acentoLivestock,
                  foreground: AppTheme.onAccentForMode('livestock'),
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: onFamilia,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassButton(
                  label: '+ Registrar cría',
                  icon: Icons.child_care_rounded,
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: onRegistrarCria,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: 'Editar',
                  icon: Icons.edit_rounded,
                  fontSize: 12.5,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: onEditar,
                ),
              ),
              if (onVender != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: GlassButton(
                    label: 'Vender',
                    icon: Icons.sell_outlined,
                    primary: true,
                    fontSize: 12.5,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    onPressed: onVender,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _InsumoCard extends StatelessWidget {
  const _InsumoCard({
    required this.insumo,
    required this.onSurtir,
    required this.onUsar,
    required this.onEditar,
    required this.onEliminar,
  });

  final Insumo insumo;
  final VoidCallback onSurtir;
  final VoidCallback? onUsar;
  final VoidCallback onEditar;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
    final bajo = insumo.bajo;
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: bajo
          ? AppTheme.danger.withValues(alpha: 0.6)
          : AppTheme.glassBorder,
      gradient: LinearGradient(
        colors: bajo
            ? [AppTheme.danger.withValues(alpha: 0.14), const Color(0xB31F3B40)]
            : const [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                bajo ? Icons.warning_amber_rounded : Icons.inventory_2_outlined,
                size: 22,
                color: bajo ? AppTheme.danger : AppTheme.sand,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  insumo.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              Text(
                '${insumo.cantidad.toStringAsFixed(insumo.cantidad % 1 == 0 ? 0 : 1)} ${insumo.unidad}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: bajo ? AppTheme.danger : AppTheme.sand,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${insumo.categoria} · mínimo ${insumo.minimo.toStringAsFixed(0)}'
            '${bajo ? ' · ¡falta surtir!' : ''}',
            style: TextStyle(
              fontSize: 11.5,
              color: bajo ? AppTheme.danger : AppTheme.mint,
              fontWeight: bajo ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '- Usar',
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  onPressed: onUsar,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: GlassButton(
                  label: '+ Surtir',
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  onPressed: onSurtir,
                ),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.edit_rounded,
                size: 34,
                iconSize: 16,
                color: AppTheme.mint,
                tooltip: 'Editar',
                onPressed: onEditar,
              ),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 34,
                iconSize: 16,
                color: AppTheme.roseMuted,
                tooltip: 'Borrar',
                onPressed: onEliminar,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// Diálogos
// =========================================================================

class _Selector extends StatelessWidget {
  const _Selector({
    required this.etiqueta,
    required this.valor,
    required this.opciones,
    required this.onChanged,
    this.icono,
  });

  final String etiqueta;
  final String valor;
  final List<(String, String)> opciones;
  final ValueChanged<String> onChanged;
  final IconData? icono;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.velvetSurface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          if (icono != null) ...[
            Icon(icono, size: 18, color: AppTheme.mint),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: valor,
                isExpanded: true,
                dropdownColor: AppTheme.glassSurface,
                style: const TextStyle(
                  color: AppTheme.ivory,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                items: [
                  for (final (v, l) in opciones)
                    DropdownMenuItem<String>(
                      value: v,
                      child: Text(
                        l,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => onChanged(v ?? ''),
                hint: Text(
                  etiqueta,
                  style: const TextStyle(color: AppTheme.mint, fontSize: 14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Campo compacto de madre/padre: abre un selector buscable.
class _ParentField extends StatelessWidget {
  const _ParentField({
    required this.etiqueta,
    required this.icono,
    required this.valor,
    required this.animales,
    required this.hembras,
    required this.onChanged,
    this.excluirId,
  });

  final String etiqueta;
  final IconData icono;
  final String? valor;
  final List<Animal> animales;
  final bool hembras;
  final String? excluirId;
  final ValueChanged<String?> onChanged;

  Animal? get _elegido {
    for (final a in animales) {
      if (a.id == valor) return a;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final elegido = _elegido;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: GlassContainer(
        onTap: () async {
          final id = await _AnimalPickerDialog.show(
            context,
            titulo: etiqueta,
            animales: animales,
            hembras: hembras,
            excluirId: excluirId,
            seleccionado: valor,
          );
          if (id != null) onChanged(id.isEmpty ? null : id);
        },
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        borderRadius: 14,
        blur: 0,
        showShadow: false,
        borderColor: elegido == null
            ? AppTheme.glassBorder
            : AppTheme.acentoLivestock.withValues(alpha: 0.55),
        child: Row(
          children: [
            Icon(icono, size: 18, color: AppTheme.mint),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    etiqueta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: AppTheme.mint.withValues(alpha: 0.8),
                    ),
                  ),
                  Text(
                    elegido == null
                        ? 'Sin especificar'
                        : '${elegido.nombreCorto} · '
                              '${elegido.raza.isEmpty ? elegido.especie : elegido.raza}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: elegido == null ? AppTheme.mint : AppTheme.ivory,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.search_rounded, size: 18, color: AppTheme.mint),
          ],
        ),
      ),
    );
  }
}

/// Selector buscable de madre/padre dentro del mismo rancho.
class _AnimalPickerDialog extends StatefulWidget {
  const _AnimalPickerDialog({
    required this.titulo,
    required this.animales,
    required this.hembras,
    this.excluirId,
    this.seleccionado,
  });

  final String titulo;
  final List<Animal> animales;
  final bool hembras;
  final String? excluirId;
  final String? seleccionado;

  static Future<String?> show(
    BuildContext context, {
    required String titulo,
    required List<Animal> animales,
    required bool hembras,
    String? excluirId,
    String? seleccionado,
  }) {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _AnimalPickerDialog(
        titulo: titulo,
        animales: animales,
        hembras: hembras,
        excluirId: excluirId,
        seleccionado: seleccionado,
      ),
    );
  }

  @override
  State<_AnimalPickerDialog> createState() => _AnimalPickerDialogState();
}

class _AnimalPickerDialogState extends State<_AnimalPickerDialog> {
  final _busqueda = TextEditingController();
  String _consulta = '';

  @override
  void dispose() {
    _busqueda.dispose();
    super.dispose();
  }

  List<Animal> get _filtrados {
    final q = _consulta.trim().toLowerCase();
    return widget.animales.where((a) {
      if (a.id == widget.excluirId) return false;
      final sexo = a.sexo;
      final sirve =
          sexo == 'unknown' ||
          (widget.hembras ? sexo == 'female' : sexo == 'male');
      if (!sirve) return false;
      if (q.isEmpty) return true;
      final campos = [a.tagId ?? '', a.especie, a.raza].join(' ').toLowerCase();
      return campos.contains(q);
    }).toList()..sort((a, b) => a.nombreCorto.compareTo(b.nombreCorto));
  }

  String _sexoTexto(String sexo) => switch (sexo) {
    'female' => 'Hembra',
    'male' => 'Macho',
    _ => 'Sin definir',
  };

  @override
  Widget build(BuildContext context) {
    final filtrados = _filtrados;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 480,
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: GlassContainer(
          padding: const EdgeInsets.all(16),
          borderRadius: 22,
          blur: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.hembras
                          ? 'Elegir madre'
                          : 'Elegir padre / semental',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  GlassIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              GlassTextField(
                controller: _busqueda,
                hint: 'Buscar arete, especie o raza',
                icon: Icons.search_rounded,
                autofocus: true,
                onChanged: (v) => setState(() => _consulta = v),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: filtrados.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _opcion(
                        titulo: 'Sin especificar',
                        icono: Icons.block_rounded,
                        seleccionado:
                            widget.seleccionado == null ||
                            widget.seleccionado!.isEmpty,
                        onTap: () => Navigator.of(context).pop(''),
                      );
                    }
                    final a = filtrados[index - 1];
                    return _opcion(
                      titulo: a.nombreCorto,
                      subtitulo:
                          '${a.especie}${a.raza.isEmpty ? '' : ' · ${a.raza}'}'
                          '${a.vendido ? ' · Finalizado' : ''}',
                      icono: a.sexo == 'female'
                          ? Icons.female_rounded
                          : a.sexo == 'male'
                          ? Icons.male_rounded
                          : Icons.help_outline_rounded,
                      sexo: _sexoTexto(a.sexo),
                      seleccionado: widget.seleccionado == a.id,
                      onTap: () => Navigator.of(context).pop(a.id),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _opcion({
    required String titulo,
    required IconData icono,
    required VoidCallback onTap,
    String? subtitulo,
    String? sexo,
    bool seleccionado = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: GlassContainer(
          onTap: onTap,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          borderRadius: 12,
          blur: 0,
          showShadow: false,
          borderColor: seleccionado
              ? AppTheme.acentoLivestock
              : AppTheme.glassBorder,
          child: Row(
            children: [
              Icon(icono, size: 18, color: AppTheme.mint),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      titulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.ivory,
                      ),
                    ),
                    if (subtitulo != null)
                      Text(
                        subtitulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.mint,
                        ),
                      ),
                  ],
                ),
              ),
              if (sexo != null)
                GlassChip(
                  label: sexo,
                  color: AppTheme.acentoLivestock,
                  textColor: AppTheme.ivory,
                  fontSize: 9.5,
                ),
              if (seleccionado) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.check_circle_rounded,
                  size: 16,
                  color: AppTheme.acentoLivestock,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Alta/edición de un animal con sexo, padres y foto comprimida.
class _AnimalFormDialog extends StatefulWidget {
  const _AnimalFormDialog({
    required this.api,
    required this.animales,
    this.animal,
    this.madreSugerida,
    this.padreSugerido,
    this.borrador,
  });

  final ApiService api;
  final List<Animal> animales;
  final Animal? animal;
  final Animal? madreSugerida;
  final Animal? padreSugerido;
  final Map<String, dynamic>? borrador;

  static Future<Animal?> show(
    BuildContext context, {
    required ApiService api,
    required List<Animal> animales,
    Animal? animal,
    Animal? madreSugerida,
    Animal? padreSugerido,
    Map<String, dynamic>? borrador,
  }) {
    return showDialog<Animal>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _AnimalFormDialog(
        api: api,
        animales: animales,
        animal: animal,
        madreSugerida: madreSugerida,
        padreSugerido: padreSugerido,
        borrador: borrador,
      ),
    );
  }

  @override
  State<_AnimalFormDialog> createState() => _AnimalFormDialogState();
}

class _AnimalFormDialogState extends State<_AnimalFormDialog> {
  static const List<String> _especies = <String>[
    'Borrego',
    'Vaca',
    'Chivo',
    'Caballo',
    'Otro',
  ];

  final _formKey = GlobalKey<FormState>();
  final _tag = TextEditingController();
  final _raza = TextEditingController();
  final _peso = TextEditingController();
  final _anios = TextEditingController();
  final _meses = TextEditingController();
  final _notas = TextEditingController();
  final _nextStepNote = TextEditingController();

  late String _especie = 'Borrego';
  String _sexo = 'unknown';
  String? _madreId;
  String? _padreId;
  DateTime? _nacimiento;
  bool _usarFecha = true;
  String? _foto;
  String? _nextStep;
  DateTime? _nextStepDate;

  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final animal = widget.animal;
    if (animal != null) {
      _tag.text = animal.tagId ?? '';
      _especie = _especies.contains(animal.especie) ? animal.especie : 'Otro';
      _raza.text = animal.raza;
      _peso.text = animal.pesoKg == 0 ? '' : animal.pesoKg.toStringAsFixed(1);
      _notas.text = animal.notas ?? '';
      _sexo = animal.sexo;
      _madreId = animal.madreId;
      _padreId = animal.padreId;
      _nacimiento = animal.nacimiento;
      _foto = animal.fotoBase64;
      _nextStep = animal.nextStep;
      _nextStepNote.text = animal.nextStepNote ?? '';
      _nextStepDate = animal.nextStepDate;
      _usarFecha = true;
    } else {
      final borrador = widget.borrador ?? const <String, dynamic>{};
      _tag.text = (borrador['tag_id'] ?? '').toString();
      _notas.text = (borrador['notes'] ?? '').toString();
      _raza.text = (borrador['breed'] ?? '').toString();
      final peso = borrador['weight_kg'];
      if (peso is num && peso > 0) _peso.text = peso.toStringAsFixed(1);
      final especie = (borrador['species'] ?? '').toString();
      if (especie.isNotEmpty) {
        _especie = _especies.contains(especie) ? especie : 'Otro';
      }
      final sexo = (borrador['sex'] ?? '').toString();
      if (sexo == 'female' || sexo == 'male') _sexo = sexo;
      final nacimiento = DateTime.tryParse(
        (borrador['birth_date'] ?? '').toString(),
      );
      if (nacimiento != null) {
        _nacimiento = nacimiento;
        _usarFecha = true;
      } else if (borrador['edad_anios'] != null ||
          borrador['edad_meses'] != null) {
        _usarFecha = false;
        _anios.text = (borrador['edad_anios'] ?? '').toString();
        _meses.text = (borrador['edad_meses'] ?? '').toString();
      }

      _madreId = widget.madreSugerida?.id ?? borrador['mother_id']?.toString();
      _padreId = widget.padreSugerido?.id ?? borrador['father_id']?.toString();
      if (widget.madreSugerida != null) {
        _especie = _especies.contains(widget.madreSugerida!.especie)
            ? widget.madreSugerida!.especie
            : 'Otro';
        _raza.text = widget.madreSugerida!.raza;
      } else if (widget.padreSugerido != null) {
        _especie = _especies.contains(widget.padreSugerido!.especie)
            ? widget.padreSugerido!.especie
            : 'Otro';
        _raza.text = widget.padreSugerido!.raza;
      }
    }
  }

  @override
  void dispose() {
    _tag.dispose();
    _raza.dispose();
    _peso.dispose();
    _anios.dispose();
    _meses.dispose();
    _notas.dispose();
    _nextStepNote.dispose();
    super.dispose();
  }

  Future<void> _mostrarSelectorFoto() async {
    final usarCamara = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: GlassContainer(
              padding: const EdgeInsets.all(16),
              borderRadius: 22,
              blur: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Elegir foto',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.ivory,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Toma una foto ahora o elige una de tu galería.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                  ),
                  const SizedBox(height: 12),
                  GlassButton(
                    label: 'Tomar foto',
                    icon: Icons.photo_camera_outlined,
                    filled: true,
                    tint: AppTheme.acentoLivestock,
                    foreground: AppTheme.onAccentForMode('livestock'),
                    fontSize: 14,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    onPressed: () => Navigator.of(sheetContext).pop(true),
                  ),
                  const SizedBox(height: 8),
                  GlassButton(
                    label: 'Elegir de galería',
                    icon: Icons.photo_library_outlined,
                    fontSize: 14,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    onPressed: () => Navigator.of(sheetContext).pop(false),
                  ),
                  const SizedBox(height: 8),
                  GlassButton(
                    label: 'Cancelar',
                    fontSize: 13,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (usarCamara == null || !mounted) return;
    final foto = await elegirFotoComprimida(usarCamara: usarCamara);
    if (foto != null && mounted) setState(() => _foto = foto);
  }

  Future<void> _elegirFechaSiguientePaso() async {
    final hoy = DateTime.now();
    final elegida = await showDatePicker(
      context: context,
      initialDate: _nextStepDate ?? hoy.add(const Duration(days: 7)),
      firstDate: DateTime(2000),
      lastDate: DateTime(hoy.year + 10, 12, 31),
    );
    if (elegida != null) setState(() => _nextStepDate = elegida);
  }

  Future<void> _elegirFecha() async {
    final elegida = await showDatePicker(
      context: context,
      initialDate: _nacimiento ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (elegida != null) setState(() => _nacimiento = elegida);
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final datos = <String, dynamic>{
        'tag_id': _tag.text.trim(),
        'species': _especie,
        'breed': _raza.text.trim(),
        'weight_kg': double.tryParse(_peso.text.replaceAll(',', '.')) ?? 0,
        'sex': _sexo,
        'mother_id': _madreId,
        'father_id': _padreId,
        'notes': _notas.text.trim(),
        'photo_base64': _foto,
        'next_step': _nextStep,
        'next_step_note': _nextStep == null
            ? null
            : (_nextStepNote.text.trim().isEmpty
                  ? null
                  : _nextStepNote.text.trim()),
        'next_step_date': _nextStep == null || _nextStepDate == null
            ? null
            : formatoFechaApi(_nextStepDate),
      };
      if (_usarFecha) {
        if (_nacimiento != null) {
          datos['birth_date'] = _nacimiento!.toUtc().toIso8601String();
        }
      } else {
        datos['edad_anios'] = int.tryParse(_anios.text.trim()) ?? 0;
        datos['edad_meses'] = int.tryParse(_meses.text.trim()) ?? 0;
      }

      final Animal guardado;
      if (widget.animal == null) {
        guardado = await widget.api.crearAnimal(datos);
      } else {
        guardado = await widget.api.actualizarAnimal(widget.animal!.id, datos);
      }
      if (!mounted) return;
      Navigator.of(context).pop(guardado);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo guardar el animal.');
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
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
            blur: 0,
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.animal == null
                              ? 'Nuevo animal'
                              : 'Editar animal',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      AnimalFoto(foto: _foto, tamano: 72),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GlassButton(
                          label: _foto == null
                              ? 'Tomar / subir foto'
                              : 'Cambiar foto',
                          icon: Icons.photo_camera_outlined,
                          fontSize: 13,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          onPressed: _mostrarSelectorFoto,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _tag,
                    hint: 'Arete / nombre (ej. M-001)',
                    icon: Icons.tag_rounded,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  _etiqueta('ESPECIE'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final especie in _especies)
                        _Chip(
                          label: especie,
                          selected: _especie == especie,
                          onTap: () => setState(() => _especie = especie),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _raza,
                    hint: 'Raza (ej. Pelibuey, Dorper)',
                    icon: Icons.pets_outlined,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _peso,
                    hint: 'Peso en kg',
                    icon: Icons.scale_outlined,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  _etiqueta('LINAJE / PADRES'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _Chip(
                        label: 'Hembra',
                        selected: _sexo == 'female',
                        onTap: () => setState(() => _sexo = 'female'),
                      ),
                      _Chip(
                        label: 'Macho',
                        selected: _sexo == 'male',
                        onTap: () => setState(() => _sexo = 'male'),
                      ),
                      _Chip(
                        label: 'Sin definir',
                        selected: _sexo == 'unknown',
                        onTap: () => setState(() => _sexo = 'unknown'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _ParentField(
                    etiqueta: 'Madre',
                    icono: Icons.female_rounded,
                    valor: _madreId,
                    animales: widget.animales,
                    hembras: true,
                    excluirId: widget.animal?.id,
                    onChanged: (v) => setState(() => _madreId = v),
                  ),
                  const SizedBox(height: 8),
                  _ParentField(
                    etiqueta: 'Padre / Semental',
                    icono: Icons.male_rounded,
                    valor: _padreId,
                    animales: widget.animales,
                    hembras: false,
                    excluirId: widget.animal?.id,
                    onChanged: (v) => setState(() => _padreId = v),
                  ),
                  const SizedBox(height: 10),
                  _etiqueta('NACIMIENTO'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _Chip(
                        label: 'Fecha de nacimiento',
                        selected: _usarFecha,
                        onTap: () => setState(() => _usarFecha = true),
                      ),
                      _Chip(
                        label: 'Edad aproximada',
                        selected: !_usarFecha,
                        onTap: () => setState(() => _usarFecha = false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_usarFecha)
                    GlassButton(
                      label: _nacimiento == null
                          ? 'Elegir fecha de nacimiento'
                          : formatDate(_nacimiento),
                      icon: Icons.cake_outlined,
                      onPressed: _elegirFecha,
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: GlassTextField(
                            controller: _anios,
                            hint: 'Años',
                            icon: Icons.event_rounded,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: GlassTextField(
                            controller: _meses,
                            hint: 'Meses',
                            icon: Icons.event_note_rounded,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _notas,
                    hint: 'Notas: vacunas, cruzas, salud...',
                    icon: Icons.notes_rounded,
                    maxLines: 3,
                    minLines: 2,
                    keyboardType: TextInputType.multiline,
                  ),
                  const SizedBox(height: 10),
                  _etiqueta('SIGUIENTE MOVIMIENTO'),
                  const SizedBox(height: 4),
                  Text(
                    _nextStep == null
                        ? 'Sin siguiente paso. Elige una acción para la familia.'
                        : formatearSiguientePaso(
                            paso: _nextStep,
                            fecha: _nextStepDate,
                            nota: _nextStepNote.text,
                          ),
                    style: const TextStyle(fontSize: 11, color: AppTheme.mint),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final paso in kNextStepsGanado)
                        _Chip(
                          label: paso,
                          selected: _nextStep == paso,
                          onTap: () => setState(
                            () => _nextStep = _nextStep == paso ? null : paso,
                          ),
                        ),
                    ],
                  ),
                  if (_nextStep != null) ...[
                    const SizedBox(height: 8),
                    GlassTextField(
                      controller: _nextStepNote,
                      hint: 'Detalle corto (ej. a las crías)',
                      icon: Icons.notes_rounded,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: GlassButton(
                            label: _nextStepDate == null
                                ? 'Fecha opcional'
                                : 'Fecha: ${formatoFechaDia(_nextStepDate)}',
                            icon: Icons.event_outlined,
                            fontSize: 13,
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            onPressed: _elegirFechaSiguientePaso,
                          ),
                        ),
                        if (_nextStepDate != null) ...[
                          const SizedBox(width: 8),
                          GlassIconButton(
                            icon: Icons.close_rounded,
                            tooltip: 'Quitar fecha',
                            size: 38,
                            iconSize: 17,
                            onPressed: () =>
                                setState(() => _nextStepDate = null),
                          ),
                        ],
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  GlassButton(
                    label: 'Guardar animal',
                    icon: Icons.save_outlined,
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

  Widget _etiqueta(String texto) {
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

/// Árbol familiar: padres y crías registradas.
class _FamiliaDialog extends StatefulWidget {
  const _FamiliaDialog({
    required this.api,
    required this.animal,
    required this.onRegistrarCria,
    required this.onEditar,
  });

  final ApiService api;
  final Animal animal;
  final Future<void> Function(Animal? madre, Animal? padre) onRegistrarCria;
  final Future<void> Function(Animal animal) onEditar;

  static Future<void> show(
    BuildContext context, {
    required ApiService api,
    required Animal animal,
    required Future<void> Function(Animal? madre, Animal? padre)
    onRegistrarCria,
    required Future<void> Function(Animal animal) onEditar,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _FamiliaDialog(
        api: api,
        animal: animal,
        onRegistrarCria: onRegistrarCria,
        onEditar: onEditar,
      ),
    );
  }

  @override
  State<_FamiliaDialog> createState() => _FamiliaDialogState();
}

class _FamiliaDialogState extends State<_FamiliaDialog> {
  Lineaje? _linaje;
  ArbolAnimal? _arbol;
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  ArbolAnimal _arbolDesdeLinaje(Lineaje linaje) {
    return ArbolAnimal.fromAnimal(
      linaje.animal,
      hijos: linaje.crias.map(ArbolAnimal.fromCria).toList(),
    );
  }

  Future<void> _cargar() async {
    if (mounted) {
      setState(() {
        _cargando = true;
        _error = null;
      });
    }
    try {
      ArbolAnimal? arbol;
      try {
        arbol = await widget.api.getArbolAnimal(widget.animal.id);
      } on ApiException {
        // Compatibilidad con backends/entornos que aún no exponen /tree.
        arbol = null;
      }
      if (!mounted) return;
      final linaje = await widget.api.getLinaje(widget.animal.id);
      if (!mounted) return;
      setState(() {
        _linaje = linaje;
        _arbol = arbol ?? _arbolDesdeLinaje(linaje);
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
        _error = 'No se pudo cargar la familia.';
        _cargando = false;
      });
    }
  }

  Animal _desdeResumen(AnimalResumen r) {
    return Animal(
      id: r.id,
      tagId: r.tagId,
      especie: r.especie,
      raza: r.raza,
      sexo: r.sexo,
      estado: r.estado,
      nacimiento: r.nacimiento,
      fotoBase64: r.fotoBase64,
      nextStep: r.nextStep,
      nextStepNote: r.nextStepNote,
      nextStepDate: r.nextStepDate,
    );
  }

  Animal _desdeCria(Cria c) {
    return Animal(
      id: c.id,
      tagId: c.tagId,
      especie: c.especie,
      raza: c.raza,
      sexo: c.sexo,
      nacimiento: c.nacimiento,
      pesoKg: c.pesoKg,
      fotoBase64: c.fotoBase64,
      estado: c.estado,
      precioVenta: c.precioVenta,
      nextStep: c.nextStep,
      nextStepNote: c.nextStepNote,
      nextStepDate: c.nextStepDate,
    );
  }

  Future<void> _abrirFicha(Animal animal) async {
    await _FamiliaDialog.show(
      context,
      api: widget.api,
      animal: animal,
      onRegistrarCria: widget.onRegistrarCria,
      onEditar: widget.onEditar,
    );
    if (mounted) await _cargar();
  }

  Future<void> _registrarCriaDesde(ArbolAnimal nodo) async {
    final animal = nodo.toAnimal();
    await widget.onRegistrarCria(
      animal.sexo == 'female' ? animal : null,
      animal.sexo == 'male' ? animal : null,
    );
    if (mounted) await _cargar();
  }

  Future<void> _editarSiguientePaso(ArbolAnimal nodo) async {
    final actualizado = await _SiguientePasoDialog.show(
      context,
      api: widget.api,
      animalId: nodo.id,
      nombre: nodo.nombreCorto,
      pasoActual: nodo.nextStep,
      notaActual: nodo.nextStepNote,
      fechaActual: nodo.nextStepDate,
    );
    if (!mounted) return;
    if (actualizado != null) {
      final linaje = _linaje;
      if (linaje != null && linaje.animal.id == actualizado.id) {
        setState(() {
          _linaje = Lineaje(
            animal: actualizado,
            madre: linaje.madre,
            padre: linaje.padre,
            crias: linaje.crias,
          );
        });
      }
      await _cargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final animal = _linaje?.animal ?? widget.animal;
    final madre = _linaje?.madre;
    final padre = _linaje?.padre;
    final crias = _linaje?.crias ?? const <Cria>[];
    final arbol = _arbol ?? (_linaje == null ? null : _arbolDesdeLinaje(_linaje!));

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 540,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: GlassContainer(
          padding: const EdgeInsets.all(18),
          borderRadius: 24,
          blur: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  AnimalFoto(foto: animal.fotoBase64, tamano: 48),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Familia de ${animal.nombreCorto}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                        Text(
                          '${animal.especie}${animal.raza.isEmpty ? '' : ' · ${animal.raza}'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.mint,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_error != null) GlassErrorBox(message: _error!),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_cargando)
                        const SizedBox(
                          height: 120,
                          child: GlassLoading(message: 'Cargando familia...'),
                        )
                      else ...[
                        if (arbol != null) ...[
                          _titulo('ÁRBOL GENEALÓGICO'),
                          Row(
                            children: [
                              const Icon(
                                Icons.pinch_outlined,
                                size: 13,
                                color: AppTheme.mint,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  'Arrastra y pellizca para explorar las ramas',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: AppTheme.mint.withValues(
                                      alpha: 0.9,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ArbolGanado(
                            raiz: arbol,
                            onAbrirFicha: (nodo) =>
                                unawaited(_abrirFicha(nodo.toAnimal())),
                            onAgregarCria: (nodo) =>
                                unawaited(_registrarCriaDesde(nodo)),
                            onEditarSiguientePaso: (nodo) =>
                                unawaited(_editarSiguientePaso(nodo)),
                          ),
                          const SizedBox(height: 12),
                        ],
                        _titulo('PADRES'),
                        _ParentRow(
                          etiqueta: 'Madre',
                          animal: madre == null ? null : _desdeResumen(madre),
                          onTap: madre == null
                              ? null
                              : () => _abrirFicha(_desdeResumen(madre)),
                        ),
                        const SizedBox(height: 6),
                        _ParentRow(
                          etiqueta: 'Padre',
                          animal: padre == null ? null : _desdeResumen(padre),
                          onTap: padre == null
                              ? null
                              : () => _abrirFicha(_desdeResumen(padre)),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xCC334B51),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppTheme.acentoLivestock,
                              width: 2,
                            ),
                          ),
                          child: Row(
                            children: [
                              AnimalFoto(foto: animal.fotoBase64, tamano: 40),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      animal.nombreCorto,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.ivory,
                                      ),
                                    ),
                                    Text(
                                      '${animal.especie}'
                                      '${animal.raza.isEmpty ? '' : ' · ${animal.raza}'}'
                                      ' · ${animal.sexo == 'female'
                                          ? 'Hembra'
                                          : animal.sexo == 'male'
                                          ? 'Macho'
                                          : 'Sin definir'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.mint,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              GlassChip(
                                label: animal.sexo == 'female'
                                    ? 'Hembra'
                                    : animal.sexo == 'male'
                                    ? 'Macho'
                                    : 'Sin definir',
                                color: AppTheme.acentoLivestock,
                                textColor: AppTheme.ivory,
                                fontSize: 9.5,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        _titulo('CRÍAS REGISTRADAS'),
                        if (crias.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              'Aún no tiene crías registradas.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.mint,
                              ),
                            ),
                          )
                        else
                          for (final cria in crias) ...[
                            _CriaRow(
                              cria: cria,
                              onTap: () => _abrirFicha(_desdeCria(cria)),
                            ),
                            const SizedBox(height: 6),
                          ],
                        const SizedBox(height: 10),
                        GlassButton(
                          label: '+ Registrar cría',
                          icon: Icons.child_care_rounded,
                          filled: true,
                          tint: AppTheme.acentoLivestock,
                          foreground: AppTheme.onAccentForMode('livestock'),
                          fontSize: 14.5,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          onPressed: () async {
                            await widget.onRegistrarCria(
                              animal.sexo == 'female' ? animal : null,
                              animal.sexo == 'male' ? animal : null,
                            );
                            if (mounted) await _cargar();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _titulo(String texto) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        texto,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: AppTheme.mint.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

/// Asigna/actualiza el siguiente movimiento de una familia o rama.
class _SiguientePasoDialog extends StatefulWidget {
  const _SiguientePasoDialog({
    required this.api,
    required this.animalId,
    required this.nombre,
    this.pasoActual,
    this.notaActual,
    this.fechaActual,
  });

  final ApiService api;
  final String animalId;
  final String nombre;
  final String? pasoActual;
  final String? notaActual;
  final DateTime? fechaActual;

  static Future<Animal?> show(
    BuildContext context, {
    required ApiService api,
    required String animalId,
    required String nombre,
    String? pasoActual,
    String? notaActual,
    DateTime? fechaActual,
  }) {
    return showDialog<Animal>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _SiguientePasoDialog(
        api: api,
        animalId: animalId,
        nombre: nombre,
        pasoActual: pasoActual,
        notaActual: notaActual,
        fechaActual: fechaActual,
      ),
    );
  }

  @override
  State<_SiguientePasoDialog> createState() => _SiguientePasoDialogState();
}

class _SiguientePasoDialogState extends State<_SiguientePasoDialog> {
  final _nota = TextEditingController();
  String? _paso;
  DateTime? _fecha;
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _paso = widget.pasoActual;
    _fecha = widget.fechaActual;
    _nota.text = widget.notaActual ?? '';
  }

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Future<void> _elegirFecha() async {
    final hoy = DateTime.now();
    final elegida = await showDatePicker(
      context: context,
      initialDate: _fecha ?? hoy.add(const Duration(days: 7)),
      firstDate: DateTime(2000),
      lastDate: DateTime(hoy.year + 10, 12, 31),
    );
    if (elegida != null) setState(() => _fecha = elegida);
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final nota = _nota.text.trim();
      final datos = <String, dynamic>{
        'next_step': _paso,
        'next_step_note': _paso == null || nota.isEmpty ? null : nota,
        'next_step_date': _paso == null || _fecha == null
            ? null
            : formatoFechaApi(_fecha),
      };
      final actualizado = await widget.api.actualizarAnimal(
        widget.animalId,
        datos,
      );
      if (!mounted) return;
      Navigator.of(context).pop(actualizado);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo guardar el siguiente paso.');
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
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
            blur: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Siguiente paso',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                Text(
                  widget.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.mint),
                ),
                const SizedBox(height: 12),
                if (_error != null) ...[
                  GlassErrorBox(message: _error!),
                  const SizedBox(height: 10),
                ],
                Text(
                  'TIPO DE ACCIÓN',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.mint.withValues(alpha: 0.85),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final paso in kNextStepsGanado)
                      _Chip(
                        label: paso,
                        selected: _paso == paso,
                        onTap: () => setState(
                          () => _paso = _paso == paso ? null : paso,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_paso == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      'Sin siguiente paso seleccionado: se limpiará al guardar.',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                    ),
                  )
                else ...[
                  GlassTextField(
                    controller: _nota,
                    hint: 'Detalle corto (opcional)',
                    icon: Icons.notes_rounded,
                    textInputAction: TextInputAction.done,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: GlassButton(
                          label: _fecha == null
                              ? 'Fecha opcional'
                              : 'Fecha: ${formatoFechaDia(_fecha)}',
                          icon: Icons.event_outlined,
                          fontSize: 13,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          onPressed: _elegirFecha,
                        ),
                      ),
                      if (_fecha != null) ...[
                        const SizedBox(width: 8),
                        GlassIconButton(
                          icon: Icons.close_rounded,
                          tooltip: 'Quitar fecha',
                          size: 38,
                          iconSize: 17,
                          onPressed: () => setState(() => _fecha = null),
                        ),
                      ],
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                GlassButton(
                  label: 'Guardar',
                  icon: Icons.save_outlined,
                  primary: true,
                  fontSize: 15,
                  padding: const EdgeInsets.symmetric(vertical: 14),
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

class _ParentRow extends StatelessWidget {
  const _ParentRow({
    required this.etiqueta,
    required this.animal,
    required this.onTap,
  });

  final String etiqueta;
  final Animal? animal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 12,
      blur: 0,
      showShadow: false,
      child: Row(
        children: [
          Icon(
            etiqueta == 'Madre' ? Icons.female_rounded : Icons.male_rounded,
            size: 18,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              animal == null
                  ? '$etiqueta: No registrado'
                  : '$etiqueta: ${animal!.nombreCorto} · ${animal!.raza.isEmpty ? animal!.especie : animal!.raza}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: animal == null ? AppTheme.mint : AppTheme.ivory,
              ),
            ),
          ),
          if (animal != null)
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: AppTheme.mint,
            ),
        ],
      ),
    );
  }
}

class _CriaRow extends StatelessWidget {
  const _CriaRow({required this.cria, required this.onTap});

  final Cria cria;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final edad = cria.nacimiento == null ? '' : edadTexto(cria.nacimiento!);
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.all(10),
      borderRadius: 12,
      blur: 0,
      showShadow: false,
      child: Row(
        children: [
          Icon(Icons.child_care_rounded, size: 18, color: AppTheme.sand),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${cria.tagId ?? cria.especie} · ${cria.pesoKg.toStringAsFixed(1)} kg',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  [
                    if (edad.isNotEmpty) edad,
                    cria.sexo == 'female'
                        ? 'Hembra'
                        : cria.sexo == 'male'
                        ? 'Macho'
                        : 'Sin definir',
                    cria.estado == 'sold' ? 'Vendido' : 'Activo',
                    if (cria.precioVenta != null)
                      formatMoney(cria.precioVenta!),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          const Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: AppTheme.mint,
          ),
        ],
      ),
    );
  }
}

/// Pide el precio de venta y finaliza el animal.
class _VenderDialog extends StatefulWidget {
  const _VenderDialog({required this.animal});

  final Animal animal;

  static Future<double?> show(BuildContext context, {required Animal animal}) {
    return showDialog<double>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _VenderDialog(animal: animal),
    );
  }

  @override
  State<_VenderDialog> createState() => _VenderDialogState();
}

class _VenderDialogState extends State<_VenderDialog> {
  final _precio = TextEditingController();

  @override
  void dispose() {
    _precio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text('Vender / finalizar ${widget.animal.nombreCorto}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Se marcará como FINALIZADO y su edad se congela. El precio se suma a los ingresos del día.',
            style: TextStyle(fontSize: 12.5),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _precio,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            decoration: const InputDecoration(
              hintText: 'Precio de venta (opcional)',
              prefixIcon: Icon(Icons.payments_outlined),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.of(
            context,
          ).pop(double.tryParse(_precio.text.replaceAll(',', '.')) ?? 0),
          child: const Text('Sí, vender'),
        ),
      ],
    );
  }
}

/// Alta/edición de un insumo de pastura o almacén.
class _InsumoFormDialog extends StatefulWidget {
  const _InsumoFormDialog({required this.api, this.insumo});

  final ApiService api;
  final Insumo? insumo;

  static Future<Insumo?> show(
    BuildContext context, {
    required ApiService api,
    Insumo? insumo,
  }) {
    return showDialog<Insumo>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _InsumoFormDialog(api: api, insumo: insumo),
    );
  }

  @override
  State<_InsumoFormDialog> createState() => _InsumoFormDialogState();
}

class _InsumoFormDialogState extends State<_InsumoFormDialog> {
  static const List<String> _categorias = <String>[
    'Pastura',
    'Alimento',
    'Medicamento',
    'Herramienta',
  ];
  static const List<String> _unidades = <String>[
    'paca',
    'bulto',
    'kg',
    'l',
    'pza',
  ];

  final _nombre = TextEditingController();
  final _cantidad = TextEditingController();
  final _minimo = TextEditingController();

  String _categoria = 'Pastura';
  String _unidad = 'paca';
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final insumo = widget.insumo;
    if (insumo != null) {
      _nombre.text = insumo.nombre;
      _cantidad.text = insumo.cantidad.toString();
      _minimo.text = insumo.minimo.toString();
      _categoria = _categorias.contains(insumo.categoria)
          ? insumo.categoria
          : 'Pastura';
      _unidad = _unidades.contains(insumo.unidad) ? insumo.unidad : 'paca';
    }
  }

  @override
  void dispose() {
    _nombre.dispose();
    _cantidad.dispose();
    _minimo.dispose();
    super.dispose();
  }

  Future<void> _guardar() async {
    if (_nombre.text.trim().isEmpty) {
      setState(() => _error = 'Escribe el nombre.');
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final cantidad =
          double.tryParse(_cantidad.text.replaceAll(',', '.')) ?? 0;
      final minimo = double.tryParse(_minimo.text.replaceAll(',', '.')) ?? 0;
      final Insumo guardado;
      if (widget.insumo == null) {
        guardado = await widget.api.crearInsumo({
          'name': _nombre.text.trim(),
          'category': _categoria,
          'quantity': cantidad,
          'unit': _unidad,
          'min_stock': minimo,
        });
      } else {
        guardado = await widget.api.actualizarInsumo(widget.insumo!.id, {
          'name': _nombre.text.trim(),
          'category': _categoria,
          'quantity': cantidad,
          'unit': _unidad,
          'min_stock': minimo,
        });
      }
      if (!mounted) return;
      Navigator.of(context).pop(guardado);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo guardar el insumo.');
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
        constraints: const BoxConstraints(maxWidth: 500),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.insumo == null
                            ? 'Nuevo insumo'
                            : 'Editar insumo',
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_error != null) ...[
                  GlassErrorBox(message: _error!),
                  const SizedBox(height: 10),
                ],
                GlassTextField(
                  controller: _nombre,
                  hint: 'Nombre (ej. Paca de alfalfa) *',
                  icon: Icons.inventory_2_outlined,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 10),
                _etiqueta('CATEGORÍA'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final categoria in _categorias)
                      _Chip(
                        label: categoria,
                        selected: _categoria == categoria,
                        onTap: () => setState(() => _categoria = categoria),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: GlassTextField(
                        controller: _cantidad,
                        hint: 'Cantidad',
                        icon: Icons.numbers_rounded,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GlassTextField(
                        controller: _minimo,
                        hint: 'Mínimo (alerta)',
                        icon: Icons.warning_amber_rounded,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _etiqueta('UNIDAD'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final unidad in _unidades)
                      _Chip(
                        label: unidad,
                        selected: _unidad == unidad,
                        onTap: () => setState(() => _unidad = unidad),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                GlassButton(
                  label: 'Guardar insumo',
                  icon: Icons.save_outlined,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 15),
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

  Widget _etiqueta(String texto) {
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

/// Registra la venta de un animal activo con precio, fecha, comprador y notas.
class _VentaDialog extends StatefulWidget {
  const _VentaDialog({required this.api});

  final ApiService api;

  static Future<Animal?> show(BuildContext context, {required ApiService api}) {
    return showDialog<Animal>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _VentaDialog(api: api),
    );
  }

  @override
  State<_VentaDialog> createState() => _VentaDialogState();
}

class _VentaDialogState extends State<_VentaDialog> {
  final _precio = TextEditingController();
  final _comprador = TextEditingController();
  final _notas = TextEditingController();

  List<Animal> _activos = <Animal>[];
  String? _animalId;
  DateTime _fecha = DateTime.now();
  bool _cargando = true;
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _precio.dispose();
    _comprador.dispose();
    _notas.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final activos = await widget.api.getAnimales(estado: 'active');
      if (!mounted) return;
      setState(() {
        _activos = activos;
        _animalId = activos.isEmpty ? null : activos.first.id;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar el ganado activo.';
        _cargando = false;
      });
    }
  }

  Future<void> _elegirFecha() async {
    final elegida = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime.now().subtract(const Duration(days: 365 * 3)),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (elegida != null) setState(() => _fecha = elegida);
  }

  Future<void> _guardar() async {
    if (_animalId == null) {
      setState(() => _error = 'Elige el animal que se vendió.');
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final vendido = await widget.api.venderAnimal(
        _animalId!,
        precio: double.tryParse(_precio.text.replaceAll(',', '.')),
        comprador: _comprador.text.trim().isEmpty
            ? null
            : _comprador.text.trim(),
        notas: _notas.text.trim().isEmpty ? null : _notas.text.trim(),
        fecha: _fecha,
      );
      if (!mounted) return;
      Navigator.of(context).pop(vendido);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo registrar la venta.');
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
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Registrar venta',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_error != null) ...[
                  GlassErrorBox(message: _error!),
                  const SizedBox(height: 10),
                ],
                if (_cargando)
                  const SizedBox(
                    height: 80,
                    child: GlassLoading(message: 'Cargando ganado...'),
                  )
                else if (_activos.isEmpty)
                  const Text(
                    'No hay animales activos para vender.',
                    style: TextStyle(color: AppTheme.mint),
                  )
                else ...[
                  _Selector(
                    etiqueta: 'Elige el animal',
                    icono: Icons.pets_outlined,
                    valor: _animalId ?? '',
                    opciones: [
                      for (final a in _activos)
                        (
                          a.id,
                          '${a.nombreCorto} · ${a.especie}'
                              '${a.raza.isEmpty ? '' : ' / ${a.raza}'} · '
                              '${a.pesoKg.toStringAsFixed(0)} kg',
                        ),
                    ],
                    onChanged: (v) => setState(() => _animalId = v),
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _precio,
                    hint: 'Precio de venta (\$)',
                    icon: Icons.payments_outlined,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    ],
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  GlassButton(
                    label: 'Fecha: ${formatDate(_fecha)}',
                    icon: Icons.event_rounded,
                    onPressed: _elegirFecha,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _comprador,
                    hint: 'Comprador (opcional)',
                    icon: Icons.person_outline_rounded,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _notas,
                    hint: 'Notas (opcional)',
                    icon: Icons.notes_rounded,
                    maxLines: 2,
                    minLines: 1,
                  ),
                  const SizedBox(height: 16),
                  GlassButton(
                    label: 'Guardar venta',
                    icon: Icons.check_rounded,
                    filled: true,
                    tint: AppTheme.accentActual,
                    foreground: AppTheme.onAccentActual,
                    fontSize: 16,
                    padding: const EdgeInsets.symmetric(vertical: 15),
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
