import 'dart:async';

import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/backup_dialog.dart';
import '../dialogs/idioma_region_dialog.dart';
import '../dialogs/onboarding_dialog.dart';
import '../dialogs/pricing_settings_dialog.dart';
import '../dialogs/subscription_modal.dart';
import '../models/comida.dart';
import '../models/cuenta.dart';
import '../models/ganado.dart';
import '../models/producto.dart';
import '../services/assistant_bridge.dart';
import '../utils/voice_order_parser.dart';
import '../models/turno.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/cambiar_modo.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/mode_banners.dart';
import '../widgets/version_badge.dart';
import 'dashboard_screen.dart';
import 'empleados_screen.dart';
import 'login_screen.dart';
import 'proveedores_screen.dart';
import 'supplier_note_creator_screen.dart';
import 'hardware_screen.dart';
import 'rancho_screen.dart';
import 'corte_meseros_screen.dart';

/// Interfaz del Modo Comida: pedido, cuentas abiertas, cocina y menú.
class FoodScreen extends StatefulWidget {
  const FoodScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route() => instantRoute<void>(const FoodScreen());

  @override
  State<FoodScreen> createState() => _FoodScreenState();
}

class _FoodScreenState extends State<FoodScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.dashboardFallback;

  int _seccion = 0; // 0 Pedido · 1 Cuentas · 2 Cocina · 3 Menú
  int _subCuenta = 0; // 0 Mesas · 1 Llevar · 2 Domicilio
  String _categoria = 'Todos';

  List<MenuItem> _menu = <MenuItem>[];
  List<PedidoAbierto> _pedidos = <PedidoAbierto>[];
  Turno? _turno;

  /// Contexto que usa la burbuja flotante del asistente.
  final Cuenta _cuentaAsistente = Cuenta();
  final List<PedidoItem> _borrador = <PedidoItem>[];

  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    unawaited(_api.refrescarSuscripcionEnSilencio());
    _cargar();
    _cargarTurno();

    // Burbuja de IA: en Modo Comida ejecuta pedidos, platillos e insumos.
    AssistantBridge.instance.registrar(
      this,
      AssistantContexto(
        cuenta: _cuentaAsistente,
        catalogo: () => const <Producto>[],
        api: _api,
        refrescar: () {
          if (mounted) unawaited(_cargar());
        },
        modo: 'comida',
        ejecutarComida: _ejecutarAsistenteComida,
      ),
    );
  }

  Future<void> _cargarTurno() async {
    try {
      final turno = await _api.getTurnoActual();
      if (mounted) setState(() => _turno = turno);
    } catch (_) {
      // Sin turno o sin conexión: la tarjeta ofrece abrirlo.
      if (mounted) setState(() => _turno = null);
    }
  }

  Future<void> _abrirTurno() async {
    final fondo = await _AbrirTurnoDialog.show(context);
    if (!mounted || fondo == null) return;
    try {
      final turno = await _api.abrirTurno(fondo);
      if (!mounted) return;
      setState(() => _turno = turno);
      _snack('Turno abierto con ${formatMoney(fondo)} en caja.');
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _cerrarTurno() async {
    final turno = _turno;
    if (turno == null) return;
    final actual = await _CerrarTurnoDialog.show(context, turno: turno);
    if (!mounted || actual == null) return;
    try {
      final cerrado = await _api.cerrarTurno(turno.id, actual);
      if (!mounted) return;
      setState(() => _turno = null);
      final diferencia = cerrado.diferencia ?? 0;
      _snack(
        diferencia.abs() < 0.005
            ? 'Turno cerrado: caja cuadrada exacta.'
            : diferencia > 0
            ? 'Turno cerrado: sobran ${formatMoney(diferencia)}.'
            : 'Turno cerrado: faltan ${formatMoney(-diferencia)}.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  @override
  void dispose() {
    AssistantBridge.instance.desregistrar(this);
    _api.dispose();
    super.dispose();
  }

  void _snack(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(AppSettings.traducirLibre(mensaje))),
      );
  }

  Future<void> _cargar() async {
    if (mounted) {
      setState(() {
        if (_menu.isEmpty && _pedidos.isEmpty) _cargando = true;
        _error = null;
      });
    }
    try {
      final menu = await _api.getMenu();
      final pedidos = await _api.getPedidos();
      if (!mounted) return;
      setState(() {
        _menu = menu;
        _pedidos = pedidos;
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
        _error = 'No se pudo cargar el menú. Revisa tu internet.';
        _cargando = false;
      });
    }
  }

  List<String> get _categorias {
    final set = <String>{'Todos'};
    for (final item in _menu) {
      set.add(item.categoria);
    }
    return set.toList();
  }

  List<MenuItem> get _menuFiltrado => _categoria == 'Todos'
      ? _menu
      : _menu.where((item) => item.categoria == _categoria).toList();

  List<PedidoAbierto> get _pedidosPorTipo {
    final tipo = switch (_subCuenta) {
      1 => 'takeout',
      2 => 'delivery',
      _ => 'table',
    };
    return _pedidos.where((p) => p.tipo == tipo).toList();
  }

  // -------------------------------------------------------------------
  // Pedido
  // -------------------------------------------------------------------
  Future<void> _elegirPlatillo(MenuItem item) async {
    if (!item.disponible) {
      _snack('${item.nombre} no está disponible por ahora.');
      return;
    }
    var modificadores = <String>[];
    var notas = '';
    var extra = 0.0;

    if (item.tieneModificadores) {
      final resultado = await _ModificadoresDialog.show(context, item: item);
      if (resultado == null || !mounted) return;
      modificadores = resultado.$1;
      notas = resultado.$2;
      extra = resultado.$3;
    }

    setState(() {
      _borrador.add(
        PedidoItem(
          nombre: item.nombre,
          precio: item.precio + extra,
          modificadores: modificadores,
          notas: notas,
        ),
      );
    });
    unawaited(HapticFeedback.selectionClick());
  }

  Future<void> _guardarPedido() async {
    if (_borrador.isEmpty) return;
    final datos = await _NuevoPedidoDialog.show(context);
    if (!mounted || datos == null) return;
    try {
      await _api.crearPedido(
        tipo: datos.tipo,
        etiqueta: datos.etiqueta,
        items: _borrador,
        cliente: datos.cliente,
        telefono: datos.telefono,
        direccion: datos.direccion,
      );
      if (!mounted) return;
      setState(() {
        _borrador.clear();
        _seccion = 1;
        _subCuenta = switch (datos.tipo) {
          'takeout' => 1,
          'delivery' => 2,
          _ => 0,
        };
      });
      await _cargar();
      _snack('Pedido de ${datos.etiqueta} abierto.');
    } on ApiException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('No se pudo guardar el pedido.');
    }
  }

  // -------------------------------------------------------------------
  // Cuentas
  // -------------------------------------------------------------------
  Future<void> _agregarMas(PedidoAbierto pedido) async {
    final nuevos = await _ElegirPlatillosDialog.show(context, menu: _menu);
    if (!mounted || nuevos == null || nuevos.isEmpty) return;
    try {
      final actualizado = await _api.actualizarPedido(
        pedido.id,
        items: [...pedido.items, ...nuevos],
      );
      if (!mounted) return;
      setState(() {
        final index = _pedidos.indexWhere((p) => p.id == pedido.id);
        if (index >= 0) _pedidos[index] = actualizado;
      });
      _snack('Se agregaron ${nuevos.length} platillo(s) a ${pedido.etiqueta}.');
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _cobrarPedido(PedidoAbierto pedido) async {
    final recibido = await _PagoPedidoDialog.show(context, pedido: pedido);
    if (!mounted || recibido == null) return;
    try {
      final resultado = await _api.cobrarPedido(
        pedido.id,
        montoRecibido: recibido,
      );
      if (!mounted) return;
      setState(() {
        _pedidos.removeWhere((p) => p.id == pedido.id);
      });
      await _cargarTurno();
      _snack(
        '${pedido.etiqueta} cobrado: ${formatMoney((resultado['total'] as num?)?.toDouble() ?? pedido.total)} '
        '· Folio ${resultado['folio'] ?? ''}',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _eliminarPedido(PedidoAbierto pedido) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Borrar esta cuenta?'),
        content: Text('${pedido.etiqueta} · ${formatMoney(pedido.total)}'),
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
      final mensaje = await _api.eliminarPedido(pedido.id);
      if (!mounted) return;
      setState(() => _pedidos.removeWhere((p) => p.id == pedido.id));
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  // -------------------------------------------------------------------
  // Cocina
  // -------------------------------------------------------------------
  static const List<String> _ordenCocina = <String>[
    'pending',
    'preparing',
    'ready',
    'served',
  ];

  Future<void> _avanzarCocina(PedidoAbierto pedido) async {
    final index = _ordenCocina.indexOf(pedido.estadoCocina);
    final siguiente =
        _ordenCocina[(index + 1).clamp(0, _ordenCocina.length - 1)];
    try {
      final actualizado = await _api.actualizarPedido(
        pedido.id,
        estadoCocina: siguiente,
      );
      if (!mounted) return;
      setState(() {
        final i = _pedidos.indexWhere((p) => p.id == pedido.id);
        if (i >= 0) _pedidos[i] = actualizado;
      });
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  // -------------------------------------------------------------------
  // Menú
  // -------------------------------------------------------------------
  Future<void> _abrirMenuForm({MenuItem? item}) async {
    final guardado = await _MenuFormDialog.show(context, api: _api, item: item);
    if (!mounted || guardado == null) return;
    setState(() {
      final index = _menu.indexWhere((m) => m.id == guardado.id);
      if (index >= 0) {
        _menu[index] = guardado;
      } else {
        _menu.add(guardado);
      }
    });
  }

  Future<void> _eliminarPlatillo(MenuItem item) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Borrar platillo?'),
        content: Text(item.nombre),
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
      final mensaje = await _api.eliminarMenu(item.id);
      if (!mounted) return;
      setState(() => _menu.removeWhere((m) => m.id == item.id));
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  // -------------------------------------------------------------------
  // Ajustes
  // -------------------------------------------------------------------
  Future<void> _abrirEmpleados() =>
      Navigator.of(context).push(EmpleadosScreen.route());

  Future<void> _abrirRespaldo() =>
      BackupDialog.show(context, api: _api, theme: _theme);

  Future<void> _abrirGuia() => OnboardingDialog.show(context);

  Future<void> _cerrarSesion() async {
    await ApiConfig.clearSession();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushAndRemoveUntil(LoginScreen.route(), (route) => false);
  }

  // -------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------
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
                _buildTurnoCard(),
                const SizedBox(height: 10),
                _buildSelector(),
                const SizedBox(height: 10),
                Expanded(
                  child: _cargando
                      ? const GlassLoading(message: 'Cargando tu menú...')
                      : _error != null && _menu.isEmpty && _pedidos.isEmpty
                      ? GlassEmptyState(
                          icon: Icons.cloud_off_rounded,
                          title: 'No hay conexión',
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
                      : switch (_seccion) {
                          1 => _buildCuentas(),
                          2 => _buildCocina(),
                          3 => _buildMenuAdmin(),
                          _ => _buildPedido(),
                        },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Ejecuta lo que pidió el asistente de comida y responde un texto breve.
  Future<String> _ejecutarAsistenteComida(String texto) async {
    final datos = await _api.parseComida(texto);
    final accion = (datos['action'] ?? '').toString();
    final orden = datos['order'] is Map
        ? Map<String, dynamic>.from(datos['order'] as Map)
        : <String, dynamic>{};

    List<PedidoItem> resolverItems() {
      final items = <PedidoItem>[];
      for (final crudo
          in ((orden['items'] as List?) ?? const []).whereType<Map>()) {
        final nombre = (crudo['name'] ?? '').toString();
        final platillo = _platilloPorNombre(nombre);
        final cantidad = (crudo['quantity'] as num?)?.toInt() ?? 1;
        final modificadores = ((crudo['modifiers'] as List?) ?? const [])
            .map((m) => m.toString())
            .toList();
        final extra = platillo == null
            ? 0.0
            : _extraModificadores(platillo, modificadores);
        items.add(
          PedidoItem(
            nombre: platillo?.nombre ?? nombre,
            cantidad: cantidad < 1 ? 1 : cantidad,
            precio: (platillo?.precio ?? 0) + extra,
            modificadores: modificadores,
            notas: (crudo['notes'] ?? '').toString(),
          ),
        );
      }
      return items;
    }

    switch (accion) {
      case 'create_order':
      case 'add_to_order':
        final items = resolverItems();
        if (items.isEmpty) return 'No entendí qué platillos pedir.';
        if (accion == 'add_to_order') {
          final etiqueta = (orden['label'] ?? '').toString().toLowerCase();
          PedidoAbierto? pedido;
          for (final p in _pedidos) {
            if (etiqueta.isEmpty ||
                p.etiqueta.toLowerCase().contains(etiqueta)) {
              pedido = p;
              break;
            }
          }
          if (pedido == null) return 'No encontré esa cuenta abierta.';
          await _api.actualizarPedido(
            pedido.id,
            items: [...pedido.items, ...items],
          );
          await _cargar();
          return 'Agregado a ${pedido.etiqueta}.';
        }
        final tipo = (orden['order_type'] ?? 'table').toString();
        final etiqueta = (orden['label'] ?? '').toString().trim();
        final abierto = await _api.crearPedido(
          tipo: tipo,
          etiqueta: etiqueta.isNotEmpty
              ? etiqueta
              : (tipo == 'table' ? 'Mesa' : 'Para llevar'),
          items: items,
          cliente: orden['customer_name']?.toString(),
          telefono: orden['customer_phone']?.toString(),
        );
        await _cargar();
        return 'Pedido abierto: ${abierto.etiqueta} '
            '(${formatMoney(abierto.total)}).';
      case 'create_menu_item':
        final mi = datos['menu_item'] is Map
            ? Map<String, dynamic>.from(datos['menu_item'] as Map)
            : <String, dynamic>{};
        final nombre = (mi['name'] ?? '').toString().trim();
        if (nombre.isEmpty) return 'Falta el nombre del platillo.';
        await _api.crearMenu(
          MenuItem(
            id: '',
            nombre: nombre,
            categoria: (mi['category'] ?? 'General').toString(),
            precio: (mi['price'] as num?)?.toDouble() ?? 0,
            costo: (mi['cost'] as num?)?.toDouble() ?? 0,
          ),
        );
        await _cargar();
        return 'Platillo $nombre creado.';
      case 'update_ingredient':
        final ing = datos['ingredient'] is Map
            ? Map<String, dynamic>.from(datos['ingredient'] as Map)
            : <String, dynamic>{};
        final nombre = (ing['name'] ?? '').toString().trim();
        final delta = (ing['delta'] as num?)?.toDouble() ?? 0;
        final unidad = ing['unit']?.toString();
        if (nombre.isEmpty || delta == 0) return 'No entendí el insumo.';
        final insumos = await _api.getInsumos();
        final insumo = _insumoPorNombre(insumos, nombre);
        if (insumo == null) {
          if (delta <= 0) return 'No encontré el insumo $nombre.';
          await _api.crearInsumo({
            'name': nombre,
            'category': 'Pastura',
            'quantity': delta,
            'unit': unidad ?? 'pza',
            'min_stock': 0,
          });
          return 'Insumo $nombre registrado.';
        }
        await _api.actualizarInsumo(insumo.id, {
          'delta': delta,
          'unit': ?unidad,
        });
        return 'Insumo $nombre ${delta > 0 ? 'surtido' : 'usado'}.';
    }
    return 'No entendí el comando.';
  }

  MenuItem? _platilloPorNombre(String consulta) {
    final q = normalizarVoz(consulta);
    if (q.isEmpty || _menu.isEmpty) return null;
    for (final item in _menu) {
      if (normalizarVoz(item.nombre) == q) return item;
    }
    for (final item in _menu) {
      final nombre = normalizarVoz(item.nombre);
      if (nombre.contains(q) || q.contains(nombre)) return item;
    }
    MenuItem? mejor;
    var mejorPuntaje = 0.0;
    final tokensQ = q.split(' ').toSet();
    for (final item in _menu) {
      final tokens = normalizarVoz(item.nombre).split(' ').toSet();
      final comunes = tokensQ.intersection(tokens).length;
      final puntaje = comunes / (tokensQ.isEmpty ? 1 : tokensQ.length);
      if (puntaje > mejorPuntaje) {
        mejorPuntaje = puntaje;
        mejor = item;
      }
    }
    return mejorPuntaje >= 0.5 ? mejor : null;
  }

  double _extraModificadores(MenuItem platillo, List<String> modificadores) {
    var extra = 0.0;
    for (final grupo in platillo.grupos.whereType<Map>()) {
      for (final opcion in (grupo['options'] as List? ?? const [])) {
        if (opcion is Map) {
          final nombre = (opcion['name'] ?? '').toString().toLowerCase();
          if (modificadores.any((m) => m.toLowerCase() == nombre)) {
            extra += (opcion['extra_price'] as num?)?.toDouble() ?? 0;
          }
        }
      }
    }
    return extra;
  }

  Insumo? _insumoPorNombre(List<Insumo> insumos, String consulta) {
    final q = normalizarVoz(consulta);
    for (final insumo in insumos) {
      final nombre = normalizarVoz(insumo.nombre);
      if (nombre == q || nombre.contains(q) || q.contains(nombre)) {
        return insumo;
      }
    }
    return null;
  }

  Widget _buildTopBar() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 20,
      blur: 0,
      child: Row(
        children: [
          const GlassIcon(
            icon: Icons.restaurant_rounded,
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
                  '${ApiConfig.nombreVisible} · '
                  '${AppSettings.countryConfig.labels.food}',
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
          if (ApiConfig.proveedoresDisponibles) ...[
            GlassIconButton(
              key: const ValueKey('proveedores-directo'),
              icon: Icons.local_shipping_outlined,
              tooltip: 'Proveedores',
              onPressed: () =>
                  Navigator.of(context).push(ProveedoresScreen.route()),
            ),
            const SizedBox(width: 8),
          ],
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
                case 'cortes':
                  await Navigator.of(context).push(CorteMeserosScreen.route());
                case 'empleados':
                  await _abrirEmpleados();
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
                  await _abrirRespaldo();
                case 'proveedores':
                  await Navigator.of(context).push(ProveedoresScreen.route());
                case 'nota_proveedor':
                  await Navigator.of(
                    context,
                  ).push(SupplierNoteCreatorScreen.route(api: _api));
                case 'modo':
                  final modo = await cambiarModoNegocio(context, _api);
                  if (!mounted) {
                    return;
                  }
                  if (modo == 'retail') {
                    Navigator.of(
                      context,
                    ).pushReplacement(DashboardScreen.route());
                  } else if (modo == 'livestock') {
                    Navigator.of(context).pushReplacement(RanchoScreen.route());
                  } else if (modo == 'hardware') {
                    Navigator.of(
                      context,
                    ).pushReplacement(HardwareScreen.route());
                  }
                case 'idioma':
                  await IdiomaRegionDialog.show(
                    context,
                    api: ApiConfig.isOwner ? _api : null,
                  );
                case 'guia':
                  await _abrirGuia();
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
                      const Icon(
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
              if (ApiConfig.isOwner) ...[
                _ajusteItem(
                  'cortes',
                  Icons.bar_chart_rounded,
                  'Ganancias / Cortes',
                ),
                if (ApiConfig.empleadosDisponibles)
                  _ajusteItem('empleados', Icons.badge_outlined, 'Empleados'),
                _ajusteItem(
                  'plan',
                  Icons.workspace_premium_outlined,
                  'Plan y Suscripción',
                ),
                _ajusteItem(
                  'margen',
                  Icons.percent_rounded,
                  'Margen de precios',
                ),
                _ajusteItem(
                  'respaldo',
                  Icons.backup_outlined,
                  'Respaldo de datos',
                ),
              ],
              if (ApiConfig.proveedoresDisponibles)
                _ajusteItem(
                  'proveedores',
                  Icons.local_shipping_outlined,
                  'Proveedores',
                ),
              _ajusteItem(
                'nota_proveedor',
                Icons.note_add_outlined,
                'Generar Nota de Proveedor',
              ),
              _ajusteItem('idioma', Icons.language_rounded, 'Idioma y Región'),
              _ajusteItem(
                'guia',
                Icons.help_outline_rounded,
                'Ver guía rápida',
              ),
              _ajusteItem('salir', Icons.logout_rounded, 'Cerrar sesión'),
              appVersionMenuItem(),
            ],
            child: const GlassIcon(
              icon: Icons.settings_outlined,
              size: 46,
              iconSize: 23,
              color: AppTheme.sand,
            ),
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _ajusteItem(
    String valor,
    IconData icono,
    String texto,
  ) {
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

  /// Tarjeta compacta del turno: abrir o cerrar en dos toques.
  Widget _buildTurnoCard() {
    final turno = _turno;
    final abierto = turno != null && turno.abierto;
    final hora = turno?.abiertoEn == null
        ? ''
        : '${turno!.abiertoEn!.hour.toString().padLeft(2, '0')}:'
              '${turno.abiertoEn!.minute.toString().padLeft(2, '0')}';
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 16,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      child: Row(
        children: [
          Icon(
            abierto ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
            size: 22,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  abierto
                      ? 'Turno abierto · $hora · Vendido: ${formatMoney(turno.ventas)}'
                      : 'Sin turno abierto',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ivory,
                  ),
                ),
                if (abierto)
                  Text(
                    ApiConfig.isOwner
                        ? 'Esperado en caja: ${formatMoney(turno.esperado)}'
                        : 'Mi venta: ${formatMoney(turno.misVentas)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: AppTheme.mint),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 130,
            child: GlassButton(
              label: abierto ? 'Cerrar Turno' : 'Abrir Turno',
              icon: abierto
                  ? Icons.point_of_sale_rounded
                  : Icons.play_arrow_rounded,
              primary: !abierto,
              fontSize: 12.5,
              padding: const EdgeInsets.symmetric(vertical: 10),
              onPressed: abierto ? _cerrarTurno : _abrirTurno,
            ),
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
          for (final (i, entrada) in [
            (0, (AppSettings.t('pedido'), Icons.add_shopping_cart_rounded)),
            (1, (AppSettings.t('cuentas'), Icons.receipt_long_outlined)),
            (
              2,
              (AppSettings.t('cocina'), Icons.local_fire_department_outlined),
            ),
            (3, (AppSettings.t('menu'), Icons.restaurant_menu_rounded)),
          ].indexed) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: _ModoTab(
                label: entrada.$2.$1,
                icon: entrada.$2.$2,
                selected: _seccion == entrada.$1,
                onTap: () => setState(() => _seccion = entrada.$1),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ------------------------------ Pedido ------------------------------
  Widget _buildPedido() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            addAutomaticKeepAlives: false,
            itemCount: _categorias.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final categoria = _categorias[index];
              final activo = _categoria == categoria;
              return _ChipCategoria(
                label: categoria,
                selected: activo,
                onTap: () => setState(() => _categoria = categoria),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _menuFiltrado.isEmpty
              ? GlassEmptyState(
                  icon: Icons.restaurant_menu_rounded,
                  title: 'Menú vacío',
                  message:
                      'Agrega platillos en la pestaña Menú para empezar a tomar pedidos.',
                  action: SizedBox(
                    width: 190,
                    child: GlassButton(
                      label: 'Ir a Menú',
                      icon: Icons.restaurant_menu_rounded,
                      onPressed: () => setState(() => _seccion = 3),
                    ),
                  ),
                )
              : RepaintBoundary(
                  child: ListView.builder(
                    key: const PageStorageKey<String>('food_menu_list'),
                    addAutomaticKeepAlives: false,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                    itemCount: _menuFiltrado.length,
                    itemBuilder: (context, index) {
                      final item = _menuFiltrado[index];
                      return Padding(
                        key: ValueKey(item.id),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _PlatilloCard(
                          item: item,
                          onTap: () => _elegirPlatillo(item),
                        ),
                      );
                    },
                  ),
                ),
        ),
        if (_borrador.isNotEmpty) _buildBorrador(),
      ],
    );
  }

  Widget _buildBorrador() {
    final total = _borrador.fold<double>(
      0,
      (suma, item) => suma + item.subtotal,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GlassContainer(
        padding: const EdgeInsets.all(12),
        borderRadius: 16,
        blur: 0,
        showShadow: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${_borrador.length} platillo(s) en este pedido',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.mint,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Total ${formatMoney(total)}',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.ivory,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _borrador.clear()),
                  child: const Text('Limpiar'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            GlassButton(
              label: 'Guardar pedido',
              icon: Icons.check_rounded,
              filled: true,
              tint: AppTheme.accentActual,
              foreground: AppTheme.onAccentActual,
              fontSize: 15.5,
              padding: const EdgeInsets.symmetric(vertical: 15),
              onPressed: _guardarPedido,
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------ Cuentas ------------------------------
  Widget _buildCuentas() {
    final pedidos = _pedidosPorTipo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final (i, entrada) in const [
              (0, ('Mesas', Icons.table_restaurant_outlined)),
              (1, ('Para llevar', Icons.shopping_bag_outlined)),
              (2, ('Domicilio', Icons.delivery_dining_outlined)),
            ].indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _ChipCategoria(
                  label: entrada.$2.$1,
                  selected: _subCuenta == entrada.$1,
                  icon: entrada.$2.$2,
                  onTap: () => setState(() => _subCuenta = entrada.$1),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: pedidos.isEmpty
              ? GlassEmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'No hay cuentas abiertas',
                  message:
                      'Los pedidos que guardes en "Pedido" aparecen aquí para agregarles más o cobrarlos.',
                )
              : RepaintBoundary(
                  child: ListView.builder(
                    key: PageStorageKey<String>('food_cuentas_$_subCuenta'),
                    addAutomaticKeepAlives: false,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                    itemCount: pedidos.length,
                    itemBuilder: (context, index) {
                      final pedido = pedidos[index];
                      return Padding(
                        key: ValueKey(pedido.id),
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _CuentaCard(
                          pedido: pedido,
                          onAgregar: () => _agregarMas(pedido),
                          onCobrar: () => _cobrarPedido(pedido),
                          onEliminar: () => _eliminarPedido(pedido),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  // ------------------------------ Cocina ------------------------------
  Widget _buildCocina() {
    final enCocina = _pedidos.where((p) => p.estadoCocina != 'served').toList()
      ..sort(
        (a, b) =>
            (a.creadoEn ?? DateTime(0)).compareTo(b.creadoEn ?? DateTime(0)),
      );
    if (enCocina.isEmpty) {
      return const GlassEmptyState(
        icon: Icons.local_fire_department_outlined,
        title: 'Cocina al día',
        message: 'No hay pedidos pendientes por preparar.',
      );
    }
    return RepaintBoundary(
      child: ListView.builder(
        key: const PageStorageKey<String>('food_cocina'),
        addAutomaticKeepAlives: false,
        scrollCacheExtent: const ScrollCacheExtent.pixels(250),
        itemCount: enCocina.length,
        itemBuilder: (context, index) {
          final pedido = enCocina[index];
          return Padding(
            key: ValueKey(pedido.id),
            padding: const EdgeInsets.only(bottom: 10),
            child: _CocinaCard(
              pedido: pedido,
              onAvanzar: () => _avanzarCocina(pedido),
            ),
          );
        },
      ),
    );
  }

  // ------------------------------ Menú admin ------------------------------
  Widget _buildMenuAdmin() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassButton(
          label: '+ Agregar platillo',
          icon: Icons.add_rounded,
          primary: true,
          fontSize: 16,
          padding: const EdgeInsets.symmetric(vertical: 16),
          onPressed: () => _abrirMenuForm(),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _menu.isEmpty
              ? GlassEmptyState(
                  icon: Icons.restaurant_menu_rounded,
                  title: 'Aún no hay platillos',
                  message: 'Agrega el primero con el botón de arriba.',
                  action: SizedBox(
                    width: 210,
                    child: GlassButton(
                      label: 'Agregar platillo',
                      icon: Icons.add_rounded,
                      onPressed: () => _abrirMenuForm(),
                    ),
                  ),
                )
              : RepaintBoundary(
                  child: ListView.builder(
                    key: const PageStorageKey<String>('food_menu_admin'),
                    addAutomaticKeepAlives: false,
                    scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                    itemCount: _menu.length,
                    itemBuilder: (context, index) {
                      final item = _menu[index];
                      return Padding(
                        key: ValueKey(item.id),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GlassContainer(
                          padding: const EdgeInsets.all(12),
                          borderRadius: 14,
                          blur: 0,
                          showShadow: false,
                          borderColor: AppTheme.glassBorder,
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      item.nombre,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.ivory,
                                      ),
                                    ),
                                    Text(
                                      '${item.categoria} · ${formatMoney(item.precio)}'
                                      '${item.tieneModificadores ? ' · con opciones' : ''}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AppTheme.mint,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              GlassIconButton(
                                icon: Icons.edit_rounded,
                                size: 36,
                                iconSize: 18,
                                color: AppTheme.mint,
                                tooltip: 'Editar',
                                onPressed: () => _abrirMenuForm(item: item),
                              ),
                              GlassIconButton(
                                icon: Icons.delete_outline_rounded,
                                size: 36,
                                iconSize: 18,
                                color: AppTheme.roseMuted,
                                tooltip: 'Borrar',
                                onPressed: () => _eliminarPlatillo(item),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

// =========================================================================
// Widgets
// =========================================================================

class _ModoTab extends StatelessWidget {
  const _ModoTab({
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

class _ChipCategoria extends StatelessWidget {
  const _ChipCategoria({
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

class _PlatilloCard extends StatelessWidget {
  const _PlatilloCard({required this.item, required this.onTap});

  final MenuItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: const LinearGradient(
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  '${item.categoria}'
                  '${item.tieneModificadores ? ' · con opciones' : ''}'
                  '${item.disponible ? '' : ' · no disponible'}',
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(item.precio),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: item.disponible ? AppTheme.sand : AppTheme.roseMuted,
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.add_circle_outline_rounded,
            size: 24,
            color: item.disponible ? AppTheme.sand : AppTheme.roseMuted,
          ),
        ],
      ),
    );
  }
}

class _CuentaCard extends StatelessWidget {
  const _CuentaCard({
    required this.pedido,
    required this.onAgregar,
    required this.onCobrar,
    required this.onEliminar,
  });

  final PedidoAbierto pedido;
  final VoidCallback onAgregar;
  final VoidCallback onCobrar;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 16,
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
            children: [
              Expanded(
                child: Text(
                  pedido.etiqueta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              _EstadoCocina(estado: pedido.estadoCocina),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.roseMuted,
                tooltip: 'Borrar cuenta',
                onPressed: onEliminar,
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final item in pedido.items)
            Text(
              '${item.cantidad}× ${item.nombre}'
              '${item.modificadores.isEmpty ? '' : ' · ${item.modificadores.join(', ')}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: AppTheme.mint),
            ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  formatMoney(pedido.total),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.sand,
                  ),
                ),
              ),
              Expanded(
                child: GlassButton(
                  label: '+ Agregar más',
                  fontSize: 12.5,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: onAgregar,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassButton(
                  label: 'Cobrar',
                  icon: Icons.payments_outlined,
                  primary: true,
                  fontSize: 12.5,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: onCobrar,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EstadoCocina extends StatelessWidget {
  const _EstadoCocina({required this.estado});

  final String estado;

  static String etiqueta(String estado) => switch (estado) {
    'preparing' => 'Preparando',
    'ready' => 'Listo',
    'served' => 'Servido',
    _ => 'Pendiente',
  };

  @override
  Widget build(BuildContext context) {
    final color = switch (estado) {
      'preparing' => AppTheme.amber,
      'ready' => AppTheme.success,
      'served' => AppTheme.mint,
      _ => AppTheme.sand,
    };
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: GlassChip(
        label: etiqueta(estado),
        color: color,
        textColor: color,
        fontSize: 10.5,
      ),
    );
  }
}

class _CocinaCard extends StatelessWidget {
  const _CocinaCard({required this.pedido, required this.onAvanzar});

  final PedidoAbierto pedido;
  final VoidCallback onAvanzar;

  String get _siguiente => switch (pedido.estadoCocina) {
    'pending' => 'Empezar (Preparando)',
    'preparing' => 'Marcar Listo',
    'ready' => 'Entregado',
    _ => 'Servido',
  };

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 16,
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
            children: [
              Expanded(
                child: Text(
                  '${pedido.etiqueta} · ${pedido.tipoLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              _EstadoCocina(estado: pedido.estadoCocina),
            ],
          ),
          const SizedBox(height: 6),
          for (final item in pedido.items) ...[
            Text(
              '${item.cantidad}× ${item.nombre}',
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.ivory,
              ),
            ),
            if (item.modificadores.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 2),
                child: Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final mod in item.modificadores)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.sand.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: AppTheme.sand.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          mod,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.sand,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (item.notas.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 2),
                child: Text(
                  'Nota: ${item.notas}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontStyle: FontStyle.italic,
                    color: AppTheme.roseMuted,
                  ),
                ),
              ),
          ],
          const SizedBox(height: 8),
          GlassButton(
            label: _siguiente,
            icon: Icons.arrow_forward_rounded,
            fontSize: 13.5,
            padding: const EdgeInsets.symmetric(vertical: 11),
            onPressed: pedido.estadoCocina == 'served' ? null : onAvanzar,
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// Diálogos
// =========================================================================

/// Selector rápido de modificadores + nota.
class _ModificadoresDialog extends StatefulWidget {
  const _ModificadoresDialog({required this.item});

  final MenuItem item;

  static Future<(List<String>, String, double)?> show(
    BuildContext context, {
    required MenuItem item,
  }) {
    return showDialog<(List<String>, String, double)>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _ModificadoresDialog(item: item),
    );
  }

  @override
  State<_ModificadoresDialog> createState() => _ModificadoresDialogState();
}

class _ModificadoresDialogState extends State<_ModificadoresDialog> {
  final Set<String> _elegidos = <String>{};
  final TextEditingController _nota = TextEditingController();

  double _extra = 0;

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  void _toggle(String nombre, double extra) {
    setState(() {
      if (_elegidos.contains(nombre)) {
        _elegidos.remove(nombre);
        _extra -= extra;
      } else {
        _elegidos.add(nombre);
        _extra += extra;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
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
                    Expanded(
                      child: Text(
                        item.nombre,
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
                Text(
                  formatMoney(item.precio + _extra),
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.sand,
                  ),
                ),
                const SizedBox(height: 10),
                for (final grupo in item.grupos)
                  if (grupo is Map) ...[
                    const SizedBox(height: 6),
                    Text(
                      (grupo['title'] ?? 'Opciones').toString(),
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: AppTheme.mint,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final opcion
                            in (grupo['options'] as List? ?? const []))
                          if (opcion is Map)
                            _ChipCategoria(
                              label:
                                  '${opcion['name'] ?? ''} '
                                  '+${formatMoney((opcion['extra_price'] as num?)?.toDouble() ?? 0)}',
                              selected: _elegidos.contains(
                                (opcion['name'] ?? '').toString(),
                              ),
                              onTap: () => _toggle(
                                (opcion['name'] ?? '').toString(),
                                (opcion['extra_price'] as num?)?.toDouble() ??
                                    0,
                              ),
                            )
                          else
                            _ChipCategoria(
                              label: opcion.toString(),
                              selected: _elegidos.contains(opcion.toString()),
                              onTap: () => _toggle(opcion.toString(), 0),
                            ),
                      ],
                    ),
                  ],
                const SizedBox(height: 12),
                GlassTextField(
                  controller: _nota,
                  hint: 'Nota corta (opcional): sin chile, bien cocido...',
                  icon: Icons.sticky_note_2_outlined,
                  textInputAction: TextInputAction.done,
                ),
                const SizedBox(height: 14),
                GlassButton(
                  label: 'Agregar al pedido',
                  icon: Icons.add_rounded,
                  primary: true,
                  fontSize: 15.5,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  onPressed: () => Navigator.of(
                    context,
                  ).pop((_elegidos.toList(), _nota.text.trim(), _extra)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NuevoPedido {
  const _NuevoPedido({
    required this.tipo,
    required this.etiqueta,
    this.cliente,
    this.telefono,
    this.direccion,
  });

  final String tipo;
  final String etiqueta;
  final String? cliente;
  final String? telefono;
  final String? direccion;
}

/// Asigna el pedido a Mesa, Para llevar o Domicilio.
class _NuevoPedidoDialog extends StatefulWidget {
  static Future<_NuevoPedido?> show(BuildContext context) {
    return showDialog<_NuevoPedido>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => const _NuevoPedidoDialog(),
    );
  }

  const _NuevoPedidoDialog();

  @override
  State<_NuevoPedidoDialog> createState() => _NuevoPedidoDialogState();
}

class _NuevoPedidoDialogState extends State<_NuevoPedidoDialog> {
  final _label = TextEditingController();
  final _cliente = TextEditingController();
  final _telefono = TextEditingController();
  final _direccion = TextEditingController();

  String _tipo = 'table';

  @override
  void dispose() {
    _label.dispose();
    _cliente.dispose();
    _telefono.dispose();
    _direccion.dispose();
    super.dispose();
  }

  void _guardar() {
    final label = _label.text.trim();
    if (label.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Escribe la mesa o el nombre.')),
      );
      return;
    }
    Navigator.of(context).pop(
      _NuevoPedido(
        tipo: _tipo,
        etiqueta: label,
        cliente: _tipo == 'table' ? null : _cliente.text.trim(),
        telefono: _tipo == 'delivery' ? _telefono.text.trim() : null,
        direccion: _tipo == 'delivery' ? _direccion.text.trim() : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hint = switch (_tipo) {
      'takeout' => 'Ej. Carlos - Para llevar',
      'delivery' => 'Ej. Ana - Domicilio',
      _ => 'Ej. Mesa 3',
    };
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 500,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '¿Dónde va el pedido?',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    for (final (tipo, label, icon) in const [
                      ('table', 'Mesa', Icons.table_restaurant_outlined),
                      ('takeout', 'Para llevar', Icons.shopping_bag_outlined),
                      ('delivery', 'Domicilio', Icons.delivery_dining_outlined),
                    ]) ...[
                      Expanded(
                        child: _ChipCategoria(
                          label: label,
                          icon: icon,
                          selected: _tipo == tipo,
                          onTap: () => setState(() => _tipo = tipo),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                GlassTextField(
                  controller: _label,
                  hint: hint,
                  icon: Icons.label_outline_rounded,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                ),
                if (_tipo != 'table') ...[
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _cliente,
                    hint: 'Nombre del cliente (opcional)',
                    icon: Icons.person_outline_rounded,
                    textInputAction: TextInputAction.next,
                  ),
                ],
                if (_tipo == 'delivery') ...[
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _telefono,
                    hint: 'Teléfono (opcional)',
                    icon: Icons.phone_outlined,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _direccion,
                    hint: 'Dirección (opcional)',
                    icon: Icons.location_on_outlined,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _guardar(),
                  ),
                ],
                const SizedBox(height: 16),
                GlassButton(
                  label: 'Abrir cuenta',
                  icon: Icons.check_rounded,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  onPressed: _guardar,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Elige platillos del menú para sumar a una cuenta existente.
class _ElegirPlatillosDialog extends StatefulWidget {
  const _ElegirPlatillosDialog({required this.menu});

  final List<MenuItem> menu;

  static Future<List<PedidoItem>?> show(
    BuildContext context, {
    required List<MenuItem> menu,
  }) {
    return showDialog<List<PedidoItem>>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _ElegirPlatillosDialog(menu: menu),
    );
  }

  @override
  State<_ElegirPlatillosDialog> createState() => _ElegirPlatillosDialogState();
}

class _ElegirPlatillosDialogState extends State<_ElegirPlatillosDialog> {
  final List<PedidoItem> _elegidos = <PedidoItem>[];

  double get _total => _elegidos.fold(0, (suma, item) => suma + item.subtotal);

  Future<void> _agregar(MenuItem item) async {
    var modificadores = <String>[];
    var notas = '';
    var extra = 0.0;
    if (item.tieneModificadores) {
      final resultado = await _ModificadoresDialog.show(context, item: item);
      if (resultado == null || !mounted) return;
      modificadores = resultado.$1;
      notas = resultado.$2;
      extra = resultado.$3;
    }
    setState(() {
      _elegidos.add(
        PedidoItem(
          nombre: item.nombre,
          precio: item.precio + extra,
          modificadores: modificadores,
          notas: notas,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Agregar más platillos',
                      style: TextStyle(
                        fontSize: 18,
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
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  addAutomaticKeepAlives: false,
                  itemCount: widget.menu.length,
                  itemBuilder: (context, index) {
                    final item = widget.menu[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _PlatilloCard(
                        item: item,
                        onTap: () => _agregar(item),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${_elegidos.length} elegido(s) · ${formatMoney(_total)}',
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.mint,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              GlassButton(
                label: 'Agregar a la cuenta',
                icon: Icons.add_shopping_cart_rounded,
                primary: true,
                fontSize: 15.5,
                padding: const EdgeInsets.symmetric(vertical: 15),
                onPressed: _elegidos.isEmpty
                    ? null
                    : () => Navigator.of(context).pop(_elegidos),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cobra una cuenta abierta con efectivo recibido.
class _PagoPedidoDialog extends StatefulWidget {
  const _PagoPedidoDialog({required this.pedido});

  final PedidoAbierto pedido;

  static Future<double?> show(
    BuildContext context, {
    required PedidoAbierto pedido,
  }) {
    return showDialog<double>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.70),
      builder: (_) => _PagoPedidoDialog(pedido: pedido),
    );
  }

  @override
  State<_PagoPedidoDialog> createState() => _PagoPedidoDialogState();
}

class _PagoPedidoDialogState extends State<_PagoPedidoDialog> {
  final _recibido = TextEditingController();

  double get _total => widget.pedido.total;

  double get _monto => parseDecimal(_recibido.text) ?? _total;

  double get _cambio {
    final diferencia = _monto - _total;
    return diferencia > 0 ? diferencia : 0;
  }

  bool get _valido => _monto + 0.005 >= _total;

  @override
  void dispose() {
    _recibido.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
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
                        'Cobrar ${widget.pedido.etiqueta}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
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
                Text(
                  formatMoney(_total),
                  style: const TextStyle(
                    fontSize: 38,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    color: AppTheme.sand,
                  ),
                ),
                const SizedBox(height: 12),
                GlassTextField(
                  controller: _recibido,
                  hint: '¿Con cuánto paga? (opcional)',
                  icon: Icons.payments_outlined,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (_valido) Navigator.of(context).pop(_monto);
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Cambio',
                        style: TextStyle(fontSize: 13.5, color: AppTheme.mint),
                      ),
                    ),
                    Text(
                      formatMoney(_cambio),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: _cambio > 0 ? AppTheme.sand : AppTheme.mint,
                      ),
                    ),
                  ],
                ),
                if (!_valido)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Lo recibido no cubre el total.',
                      style: TextStyle(color: AppTheme.danger, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 14),
                GlassButton(
                  label: 'COBRAR ${formatMoney(_total)}',
                  icon: Icons.payments_rounded,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  onPressed: _valido
                      ? () => Navigator.of(context).pop(_monto)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Alta/edición de un platillo del menú.
class _MenuFormDialog extends StatefulWidget {
  const _MenuFormDialog({required this.api, this.item});

  final ApiService api;
  final MenuItem? item;

  static Future<MenuItem?> show(
    BuildContext context, {
    required ApiService api,
    MenuItem? item,
  }) {
    return showDialog<MenuItem>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _MenuFormDialog(api: api, item: item),
    );
  }

  @override
  State<_MenuFormDialog> createState() => _MenuFormDialogState();
}

class _MenuFormDialogState extends State<_MenuFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _categoria = TextEditingController();
  final _precio = TextEditingController();
  final _costo = TextEditingController();
  final _grupos = TextEditingController();

  bool _disponible = true;
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    if (item != null) {
      _nombre.text = item.nombre;
      _categoria.text = item.categoria;
      _precio.text = item.precio.toStringAsFixed(2);
      _costo.text = item.costo.toStringAsFixed(2);
      _grupos.text = item.grupos.map(_grupoTexto).join('\n');
      _disponible = item.disponible;
    }
  }

  String _grupoTexto(dynamic grupo) {
    if (grupo is! Map) return grupo.toString();
    final opciones = (grupo['options'] as List? ?? const [])
        .map((opcion) {
          if (opcion is Map) {
            return '${opcion['name']} +${opcion['extra_price'] ?? 0}';
          }
          return opcion.toString();
        })
        .join(', ');
    return '${grupo['title'] ?? 'Opciones'}: $opciones';
  }

  /// "Preparación: Con todo, Sin cebolla" / "Extras: Queso +10".
  List<Map<String, dynamic>> _parseGrupos(String texto) {
    final grupos = <Map<String, dynamic>>[];
    for (final linea in texto.split('\n')) {
      final limpia = linea.trim();
      if (limpia.isEmpty) continue;
      final partes = limpia.split(':');
      final titulo = partes.first.trim();
      final resto = partes.length > 1 ? partes.sublist(1).join(':') : '';
      final opciones = <dynamic>[];
      for (final opcion in resto.split(',')) {
        final textoOpcion = opcion.trim();
        if (textoOpcion.isEmpty) continue;
        final extra = RegExp(
          r'^(.*?)\\s*\\+\\s*([0-9.,]+)$',
        ).firstMatch(textoOpcion);
        if (extra != null) {
          opciones.add({
            'name': extra.group(1)!.trim(),
            'extra_price':
                double.tryParse(extra.group(2)!.replaceAll(',', '.')) ?? 0,
          });
        } else {
          opciones.add(textoOpcion);
        }
      }
      grupos.add({'title': titulo, 'options': opciones});
    }
    return grupos;
  }

  @override
  void dispose() {
    _nombre.dispose();
    _categoria.dispose();
    _precio.dispose();
    _costo.dispose();
    _grupos.dispose();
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
      final precio =
          double.tryParse(_precio.text.trim().replaceAll(',', '.')) ?? 0;
      final costo =
          double.tryParse(_costo.text.trim().replaceAll(',', '.')) ?? 0;
      final grupos = _parseGrupos(_grupos.text);
      final MenuItem resultado;
      if (widget.item == null) {
        resultado = await widget.api.crearMenu(
          MenuItem(
            id: '',
            nombre: _nombre.text.trim(),
            categoria: _categoria.text.trim().isEmpty
                ? 'General'
                : _categoria.text.trim(),
            precio: precio,
            costo: costo,
            disponible: _disponible,
            grupos: grupos,
          ),
        );
      } else {
        resultado = await widget.api.actualizarMenu(widget.item!.id, {
          'name': _nombre.text.trim(),
          'category': _categoria.text.trim().isEmpty
              ? 'General'
              : _categoria.text.trim(),
          'price': precio,
          'cost': costo,
          'available': _disponible,
          'modifier_groups': grupos,
        });
      }
      if (!mounted) return;
      Navigator.of(context).pop(resultado);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo guardar el platillo.');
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
          maxWidth: 540,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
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
                          widget.item == null
                              ? 'Agregar platillo'
                              : 'Editar platillo',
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
                    hint: 'Nombre del platillo *',
                    icon: Icons.restaurant_menu_rounded,
                    autofocus: true,
                    textInputAction: TextInputAction.next,
                    validator: (v) =>
                        (v ?? '').trim().isEmpty ? 'Escribe el nombre' : null,
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _categoria,
                    hint: 'Categoría (Platillos, Bebidas...)',
                    icon: Icons.category_outlined,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: GlassTextField(
                          controller: _precio,
                          hint: 'Precio (\$) *',
                          icon: Icons.attach_money_rounded,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,]'),
                            ),
                          ],
                          textInputAction: TextInputAction.next,
                          validator: (v) =>
                              double.tryParse((v ?? '').replaceAll(',', '.')) ==
                                  null
                              ? 'Precio inválido'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassTextField(
                          controller: _costo,
                          hint: 'Costo (opcional)',
                          icon: Icons.price_change_outlined,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.allow(
                              RegExp(r'[0-9.,]'),
                            ),
                          ],
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  GlassTextField(
                    controller: _grupos,
                    hint:
                        'Opciones (una por línea):\n'
                        'Preparación: Con todo, Sin cebolla\n'
                        'Extras: Queso extra +10, Tocino +15',
                    icon: Icons.tune_rounded,
                    maxLines: 4,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _disponible = !_disponible),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Checkbox(
                            value: _disponible,
                            onChanged: (v) =>
                                setState(() => _disponible = v ?? false),
                            activeColor: AppTheme.sand,
                            checkColor: AppTheme.velvetBlack,
                            side: const BorderSide(
                              color: AppTheme.mint,
                              width: 1.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Disponible para vender',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: AppTheme.ivory,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  GlassButton(
                    label: 'Guardar platillo',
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
}

// =========================================================================
// Diálogos de turno
// =========================================================================

/// Pide el fondo inicial de caja.
class _AbrirTurnoDialog extends StatefulWidget {
  const _AbrirTurnoDialog();

  static Future<double?> show(BuildContext context) {
    return showDialog<double>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => const _AbrirTurnoDialog(),
    );
  }

  @override
  State<_AbrirTurnoDialog> createState() => _AbrirTurnoDialogState();
}

class _AbrirTurnoDialogState extends State<_AbrirTurnoDialog> {
  final _fondo = TextEditingController(text: '500');

  @override
  void dispose() {
    _fondo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: GlassContainer(
          padding: const EdgeInsets.all(20),
          borderRadius: 24,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Abrir Turno',
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.ivory,
                ),
              ),
              const SizedBox(height: 12),
              GlassTextField(
                controller: _fondo,
                hint: 'Fondo inicial en caja (\$)',
                icon: Icons.payments_outlined,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                ],
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  final valor = parseDecimal(_fondo.text) ?? 0;
                  Navigator.of(context).pop(valor);
                },
              ),
              const SizedBox(height: 14),
              GlassButton(
                label: 'Abrir Turno',
                icon: Icons.play_arrow_rounded,
                primary: true,
                fontSize: 16,
                padding: const EdgeInsets.symmetric(vertical: 16),
                onPressed: () {
                  final valor = parseDecimal(_fondo.text) ?? 0;
                  Navigator.of(context).pop(valor);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pide el dinero contado y calcula sobra / falta / cuadra.
class _CerrarTurnoDialog extends StatefulWidget {
  const _CerrarTurnoDialog({required this.turno});

  final Turno turno;

  static Future<double?> show(BuildContext context, {required Turno turno}) {
    return showDialog<double>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.70),
      builder: (_) => _CerrarTurnoDialog(turno: turno),
    );
  }

  @override
  State<_CerrarTurnoDialog> createState() => _CerrarTurnoDialogState();
}

class _CerrarTurnoDialogState extends State<_CerrarTurnoDialog> {
  final _contado = TextEditingController();

  double get _actual => parseDecimal(_contado.text) ?? 0;

  double get _diferencia => _actual - widget.turno.esperado;

  @override
  void dispose() {
    _contado.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diferencia = _diferencia;
    final tieneValor = _contado.text.trim().isNotEmpty;
    final (etiqueta, color) = !tieneValor
        ? ('Escribe el conteo', AppTheme.mint)
        : diferencia.abs() < 0.005
        ? ('Cuadra exacto', AppTheme.sand)
        : diferencia > 0
        ? ('Sobra ${formatMoney(diferencia)}', AppTheme.sand)
        : ('Falta ${formatMoney(-diferencia)}', AppTheme.terracottaLight);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(20),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Cerrar Turno / Corte',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Esperado en caja: ${formatMoney(widget.turno.esperado)}'
                  '\nVendido en el turno: ${formatMoney(widget.turno.ventas)}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: AppTheme.mint,
                  ),
                ),
                const SizedBox(height: 12),
                GlassTextField(
                  controller: _contado,
                  hint: '¿Cuánto dinero hay en caja? (\$)',
                  icon: Icons.calculate_outlined,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  ],
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (tieneValor) Navigator.of(context).pop(_actual);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  etiqueta,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                const SizedBox(height: 14),
                GlassButton(
                  label: 'Cerrar Turno',
                  icon: Icons.lock_outline_rounded,
                  primary: true,
                  fontSize: 16,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  onPressed: tieneValor
                      ? () => Navigator.of(context).pop(_actual)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
