import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/backup_dialog.dart';
import '../dialogs/checkout_dialog.dart';
import '../dialogs/onboarding_dialog.dart';
import '../models/anaquel.dart';
import '../models/cotizacion.dart';
import '../models/cuenta.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../services/assistant_bridge.dart';
import '../theme/app_theme.dart';
import '../utils/cambiar_modo.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import 'dashboard_screen.dart';
import 'empleados_screen.dart';
import 'food_screen.dart';
import 'rancho_screen.dart';
import 'login_screen.dart';

/// Modo Ferretería: cotizaciones, inventario técnico y asistente de IA.
class HardwareScreen extends StatefulWidget {
  const HardwareScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route() => instantRoute<void>(const HardwareScreen());

  @override
  State<HardwareScreen> createState() => _HardwareScreenState();
}

class _HardwareScreenState extends State<HardwareScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.dashboardFallback;
  final Cuenta _cuenta = Cuenta();

  int _seccion = 0; // 0 Cotizaciones · 1 Inventario
  List<Cotizacion> _cotizaciones = <Cotizacion>[];
  List<Producto> _productos = <Producto>[];
  List<Anaquel> _anaqueles = <Anaquel>[];
  String? _anaquelFiltro; // null = todos · '' = sin anaquel · id = anaquel
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _cargarAnaquelesCache();
    _cargar();

    AssistantBridge.instance.registrar(
      this,
      AssistantContexto(
        cuenta: _cuenta,
        catalogo: () => _productos,
        api: _api,
        refrescar: () {
          if (mounted) setState(() {});
        },
        modo: 'ferreteria',
        ejecutarHardware: _ejecutarAsistenteHardware,
      ),
    );
  }

  @override
  void dispose() {
    AssistantBridge.instance.desregistrar(this);
    _api.dispose();
    super.dispose();
  }

  String get _anaquelesCacheKey =>
      'cached_hardware_shelves_${ApiConfig.storeId ?? 'anon'}_hardware';

  Future<void> _cargarAnaquelesCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_anaquelesCacheKey);
      if (raw == null || raw.isEmpty) return;
      final datos = jsonDecode(raw);
      if (datos is! List) return;
      final lista = datos
          .whereType<Map>()
          .map((item) => Anaquel.fromJson(Map<String, dynamic>.from(item)))
          .where((a) => a.id.isNotEmpty && a.nombre.isNotEmpty)
          .toList();
      if (!mounted || lista.isEmpty) return;
      setState(() => _anaqueles = lista);
    } catch (_) {
      // Sin caché disponible: se usará la lista del servidor.
    }
  }

  Future<void> _guardarAnaquelesCache(List<Anaquel> lista) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _anaquelesCacheKey,
        jsonEncode(lista.map((a) => a.toJson()).toList()),
      );
    } catch (_) {
      // La caché es opcional; no bloquea la pantalla.
    }
  }

  Future<void> _cargar() async {
    if (mounted) {
      setState(() {
        if (_productos.isEmpty && _cotizaciones.isEmpty) _cargando = true;
        _error = null;
      });
    }
    try {
      final productos = await _api.getProductos(limit: 500, modulo: 'hardware');
      final cotizaciones = await _api.getCotizaciones();
      List<Anaquel>? anaqueles;
      try {
        anaqueles = await _api.getAnaqueles();
        await _guardarAnaquelesCache(anaqueles);
      } catch (_) {
        // Si falla la carga de anaqueles se conserva la caché local.
        anaqueles = null;
      }
      if (!mounted) return;
      setState(() {
        _productos = productos;
        _cotizaciones = cotizaciones;
        if (anaqueles != null) {
          _anaqueles = anaqueles;
          final filtro = _anaquelFiltro;
          if (filtro != null &&
              filtro.isNotEmpty &&
              !_anaqueles.any((a) => a.id == filtro)) {
            _anaquelFiltro = null;
          }
        }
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
        _error = 'No se pudo cargar la ferretería. Revisa tu internet.';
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

  String? _nombreAnaquel(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final anaquel in _anaqueles) {
      if (anaquel.id == id) return anaquel.nombre;
    }
    return null;
  }

  List<Producto> get _productosFiltrados {
    final filtro = _anaquelFiltro;
    if (filtro == null) return _productos;
    if (filtro.isEmpty) {
      return _productos.where((p) => (p.shelfId ?? '').isEmpty).toList();
    }
    return _productos.where((p) => p.shelfId == filtro).toList();
  }

  Future<void> _abrirGestorAnaqueles() async {
    final resultado = await _GestorAnaquelesDialog.show(
      context,
      api: _api,
      anaqueles: _anaqueles,
    );
    if (!mounted || resultado == null) return;
    setState(() {
      _anaqueles = resultado;
      final filtro = _anaquelFiltro;
      if (filtro != null &&
          filtro.isNotEmpty &&
          !_anaqueles.any((a) => a.id == filtro)) {
        _anaquelFiltro = null;
      }
    });
    await _guardarAnaquelesCache(_anaqueles);
    // Al borrar un anaquel el backend deja sus productos sin anaquel.
    await _cargar();
  }

  Future<void> _asignarAnaquel(Producto producto) async {
    final elegido = await _ElegirAnaquelDialog.show(
      context,
      anaqueles: _anaqueles,
      actual: producto.shelfId,
    );
    if (!mounted || elegido == null) return;
    final nuevo = elegido.isEmpty ? null : elegido;
    if ((producto.shelfId ?? '') == (nuevo ?? '')) return;
    try {
      final actualizado = await _api.actualizarProducto(
        producto.id,
        shelfId: nuevo,
        limpiarShelf: nuevo == null,
      );
      if (!mounted) return;
      setState(() {
        final i = _productos.indexWhere((p) => p.id == actualizado.id);
        if (i >= 0) _productos[i] = actualizado;
      });
      _snack(
        nuevo == null
            ? '${producto.nombre} quedó sin anaquel.'
            : '${producto.nombre} movido a ${_nombreAnaquel(nuevo) ?? 'anaquel'}.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  // ---------------------- Asistente IA ----------------------
  Producto? _productoPorNombre(String consulta) {
    final q = consulta.toLowerCase().trim();
    if (q.isEmpty) return null;
    for (final p in _productos) {
      final campos = '${p.nombre} ${p.marca ?? ''} ${p.medida ?? ''}'
          .toLowerCase();
      if (campos.contains(q)) return p;
    }
    for (final p in _productos) {
      if (q.contains(p.nombre.toLowerCase())) return p;
    }
    return null;
  }

  Future<String> _ejecutarAsistenteHardware(String texto) async {
    final datos = await _api.parseHardware(texto);
    final accion = (datos['action'] ?? 'add_to_sale').toString();
    final items = ((datos['items'] as List?) ?? const [])
        .whereType<Map>()
        .map((i) => Map<String, dynamic>.from(i))
        .toList();
    final nueva = datos['new_product'] is Map
        ? Map<String, dynamic>.from(datos['new_product'] as Map)
        : <String, dynamic>{};

    switch (accion) {
      case 'create_quote':
        final renglones = <CotizacionItem>[];
        for (final i in items) {
          final nombre = (i['name'] ?? '').toString();
          final producto = _productoPorNombre(nombre);
          renglones.add(
            CotizacionItem(
              itemId: producto?.id,
              nombre: producto?.nombre ?? nombre,
              medida: (i['size_spec'] ?? producto?.medida)?.toString(),
              cantidad: (i['quantity'] as num?)?.toDouble() ?? 1,
              unidad: (i['unit_type'] ?? producto?.unidad ?? 'pza').toString(),
              precioUnitario:
                  (i['unit_price'] as num?)?.toDouble() ??
                  producto?.precioVenta ??
                  0,
            ),
          );
        }
        if (renglones.isEmpty) return 'No entendí los productos a cotizar.';
        final creada = await _api.crearCotizacion(
          cliente: datos['customer_name']?.toString(),
          proyecto: datos['project_name']?.toString(),
          items: renglones,
        );
        await _cargar();
        return 'Cotización creada: ${formatMoney(creada.total)}.';
      case 'create_product':
        final nombre = (nueva['name'] ?? '').toString().trim();
        if (nombre.isEmpty) return 'Falta el nombre del producto.';
        String? shelfId;
        final shelfNombre = (nueva['shelf'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (shelfNombre.isNotEmpty) {
          for (final anaquel in _anaqueles) {
            if (anaquel.nombre.toLowerCase() == shelfNombre) {
              shelfId = anaquel.id;
              break;
            }
          }
        }
        final creado = await _api.crearProducto(
          ProductoInput(
            nombre: nombre,
            cantidad: ((nueva['quantity'] as num?)?.toInt() ?? 1),
            precioVenta: (nueva['price'] as num?)?.toDouble() ?? 0,
            categoria: 'Ferretería',
            marca: nueva['brand']?.toString(),
            medida: nueva['size_spec']?.toString(),
            ubicacion: nueva['location']?.toString(),
            shelfId: shelfId,
            unidad: nueva['unit_type']?.toString() ?? 'pza',
            proveedor: nueva['supplier']?.toString(),
            modulo: 'hardware',
          ),
        );
        await _cargar();
        return shelfId == null
            ? 'Producto ${creado.nombre} creado.'
            : 'Producto ${creado.nombre} creado en ${_nombreAnaquel(shelfId) ?? 'su anaquel'}.';
      case 'restock_product':
        final nombre = items.isNotEmpty
            ? (items.first['name'] ?? '').toString()
            : (nueva['name'] ?? '').toString();
        final producto = _productoPorNombre(nombre);
        if (producto == null) return 'No encontré el producto para surtir.';
        final cantidad = items.isNotEmpty
            ? ((items.first['quantity'] as num?)?.toInt() ?? 1)
            : ((nueva['quantity'] as num?)?.toInt() ?? 1);
        await _api.ajustarStock(producto.id, cantidad <= 0 ? 1 : cantidad);
        await _cargar();
        return '${producto.nombre} surtido.';
      default: // add_to_sale
        var agregados = 0;
        for (final i in items) {
          final producto = _productoPorNombre((i['name'] ?? '').toString());
          if (producto == null) continue;
          _cuenta.agregar(
            producto,
            cantidad: ((i['quantity'] as num?)?.toInt() ?? 1).clamp(1, 99),
          );
          agregados += 1;
        }
        setState(() {});
        return agregados == 0
            ? 'No encontré esos productos en el inventario.'
            : '$agregados producto(s) agregados a la venta.';
    }
  }

  // ---------------------- Acciones ----------------------
  Future<void> _abrirCotizacion() async {
    final creada = await _NuevaCotizacionDialog.show(
      context,
      api: _api,
      productos: _productos,
    );
    if (!mounted || creada == null) return;
    setState(() => _cotizaciones.insert(0, creada));
    _snack('Cotización de ${formatMoney(creada.total)} creada.');
  }

  Future<void> _convertir(Cotizacion cotizacion) async {
    final confirmar = await _confirmar(
      '¿Convertir en venta?',
      '${cotizacion.proyecto ?? cotizacion.cliente ?? 'Cotización'} · '
          '${formatMoney(cotizacion.total)}',
      'Sí, cobrar',
    );
    if (!confirmar) return;
    try {
      final resultado = await _api.convertirCotizacion(cotizacion.id);
      if (!mounted) return;
      _snack(
        'Venta ${resultado['folio'] ?? ''}: '
        '${formatMoney((resultado['total'] as num?)?.toDouble() ?? cotizacion.total)}',
      );
      await _cargar();
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _eliminar(Cotizacion cotizacion) async {
    final confirmar = await _confirmar(
      '¿Borrar esta cotización?',
      cotizacion.proyecto ?? cotizacion.cliente ?? '',
      'Sí, borrar',
    );
    if (!confirmar) return;
    try {
      final mensaje = await _api.eliminarCotizacion(cotizacion.id);
      if (!mounted) return;
      setState(() => _cotizaciones.removeWhere((c) => c.id == cotizacion.id));
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<bool> _confirmar(String titulo, String detalle, String aceptar) async {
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
            child: Text(aceptar),
          ),
        ],
      ),
    );
    return resultado ?? false;
  }

  Future<void> _abrirCobro() async {
    final resultado = await CheckoutDialog.show(
      context,
      api: _api,
      theme: _theme,
      cuenta: _cuenta,
      modulo: 'hardware',
      catalogo: _productos,
    );
    if (!mounted) return;
    setState(() {});
    if ((resultado?.factura) != null) {
      await _cargar();
    }
  }

  Future<void> _cerrarSesion() async {
    await ApiConfig.clearSession();
    if (!mounted) return;
    Navigator.of(
      context,
    ).pushAndRemoveUntil(LoginScreen.route(), (route) => false);
  }

  // ---------------------- Build ----------------------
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
                Expanded(
                  child: _cargando
                      ? const GlassLoading(message: 'Cargando ferretería...')
                      : _error != null &&
                            _productos.isEmpty &&
                            _cotizaciones.isEmpty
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
                      : _seccion == 0
                      ? _buildCotizaciones()
                      : _buildInventario(),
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
          const GlassIcon(
            icon: Icons.handyman_rounded,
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
                  '${ApiConfig.nombreVisible} · Ferretería',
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
                  } else if (modo == 'livestock') {
                    Navigator.of(context).pushReplacement(RanchoScreen.route());
                  } else if (modo == 'retail') {
                    Navigator.of(
                      context,
                    ).pushReplacement(DashboardScreen.route());
                  }
                case 'empleados':
                  await Navigator.of(context).push(EmpleadosScreen.route());
                case 'respaldo':
                  await BackupDialog.show(context, api: _api, theme: _theme);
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
                        color: AppTheme.accentForMode(ApiConfig.businessMode),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Tipo de negocio: ${modoNombre(ApiConfig.businessMode)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.accentForMode(
                              ApiConfig.businessMode,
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
                          'Tipo de negocio: ${modoNombre(ApiConfig.businessMode)}',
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
              if (ApiConfig.isOwner)
                _ajuste('empleados', Icons.badge_outlined, 'Empleados'),
              if (ApiConfig.isOwner)
                _ajuste('respaldo', Icons.backup_outlined, 'Respaldo de datos'),
              _ajuste('guia', Icons.help_outline_rounded, 'Ver guía rápida'),
              _ajuste('salir', Icons.logout_rounded, 'Cerrar sesión'),
            ],
            child: const GlassIcon(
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
              label: 'Cotizaciones',
              icon: Icons.request_quote_outlined,
              selected: _seccion == 0,
              onTap: () => setState(() => _seccion = 0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _Tab(
              label: 'Inventario',
              icon: Icons.inventory_2_outlined,
              selected: _seccion == 1,
              onTap: () => setState(() => _seccion = 1),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCotizaciones() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassButton(
          label: '+ Nueva cotización',
          icon: Icons.add_rounded,
          filled: true,
          tint: AppTheme.accentActual,
          foreground: AppTheme.onAccentActual,
          fontSize: 15.5,
          padding: const EdgeInsets.symmetric(vertical: 14),
          onPressed: _abrirCotizacion,
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _cotizaciones.isEmpty
              ? GlassEmptyState(
                  icon: Icons.request_quote_outlined,
                  title: 'Aún no hay cotizaciones',
                  message:
                      'Crea la primera: eliges los productos y el cliente.',
                  action: SizedBox(
                    width: 210,
                    child: GlassButton(
                      label: 'Nueva cotización',
                      icon: Icons.add_rounded,
                      onPressed: _abrirCotizacion,
                    ),
                  ),
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('ferreteria_cotizaciones'),
                  addAutomaticKeepAlives: false,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _cotizaciones.length,
                  itemBuilder: (context, index) {
                    final cotizacion = _cotizaciones[index];
                    return Padding(
                      key: ValueKey(cotizacion.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _CotizacionCard(
                        cotizacion: cotizacion,
                        onConvertir: cotizacion.estado == 'pending'
                            ? () => _convertir(cotizacion)
                            : null,
                        onEliminar: () => _eliminar(cotizacion),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildInventario() {
    final filtrados = _productosFiltrados;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_cuenta.vacia)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GlassContainer(
              padding: const EdgeInsets.all(10),
              borderRadius: 14,
              blur: 0,
              showShadow: false,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${_cuenta.unidades} art. · ${formatMoney(_cuenta.total)}',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 150,
                    child: GlassButton(
                      label: 'Cobrar venta',
                      primary: true,
                      fontSize: 13,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      onPressed: _abrirCobro,
                    ),
                  ),
                ],
              ),
            ),
          ),
        _buildFiltroAnaqueles(),
        const SizedBox(height: 8),
        Expanded(
          child: filtrados.isEmpty
              ? GlassEmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: _productos.isEmpty
                      ? 'Sin productos'
                      : 'Sin productos en este anaquel',
                  message: _productos.isEmpty
                      ? 'Agrega productos desde el Modo Tienda.'
                      : 'Prueba con otro anaquel o muestra todos.',
                  action: _productos.isEmpty
                      ? null
                      : SizedBox(
                          width: 180,
                          child: GlassButton(
                            label: 'Ver todos',
                            icon: Icons.clear_all_rounded,
                            onPressed: () =>
                                setState(() => _anaquelFiltro = null),
                          ),
                        ),
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('ferreteria_inventario'),
                  addAutomaticKeepAlives: false,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(250),
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: filtrados.length,
                  itemBuilder: (context, index) {
                    final producto = filtrados[index];
                    return Padding(
                      key: ValueKey(producto.id),
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _ProductoHardwareCard(
                        producto: producto,
                        anaquelNombre: _nombreAnaquel(producto.shelfId),
                        onAsignarAnaquel: () => _asignarAnaquel(producto),
                        onSurtir: () async {
                          try {
                            final actualizado = await _api.ajustarStock(
                              producto.id,
                              1,
                            );
                            if (!mounted) return;
                            setState(() {
                              final i = _productos.indexWhere(
                                (p) => p.id == actualizado.id,
                              );
                              if (i >= 0) _productos[i] = actualizado;
                            });
                          } on ApiException catch (error) {
                            _snack(error.message);
                          }
                        },
                        onAgregar: () {
                          _cuenta.agregar(producto);
                          setState(() {});
                          _snack('${producto.nombre} agregado a la venta.');
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildFiltroAnaqueles() {
    final sinAnaquel = _productos
        .where((p) => (p.shelfId ?? '').isEmpty)
        .length;
    final chips = <Widget>[
      _AnaquelChip(
        label: 'Todos',
        selected: _anaquelFiltro == null,
        onTap: () => setState(() => _anaquelFiltro = null),
      ),
      for (final anaquel in _anaqueles)
        _AnaquelChip(
          label: anaquel.nombre,
          selected: _anaquelFiltro == anaquel.id,
          onTap: () => setState(() {
            _anaquelFiltro = _anaquelFiltro == anaquel.id ? null : anaquel.id;
          }),
        ),
      if (sinAnaquel > 0)
        _AnaquelChip(
          label: 'Sin anaquel',
          selected: _anaquelFiltro == '',
          onTap: () => setState(() {
            _anaquelFiltro = _anaquelFiltro == '' ? null : '';
          }),
        ),
    ];
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              addAutomaticKeepAlives: false,
              itemCount: chips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) => Center(child: chips[index]),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _abrirGestorAnaqueles,
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: AppTheme.accentActual.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppTheme.accentActual.withValues(alpha: 0.55),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.storage_rounded,
                      size: 17,
                      color: AppTheme.accentActual,
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'Anaqueles',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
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

class _CotizacionCard extends StatelessWidget {
  const _CotizacionCard({
    required this.cotizacion,
    required this.onConvertir,
    required this.onEliminar,
  });

  final Cotizacion cotizacion;
  final VoidCallback? onConvertir;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
    final color = switch (cotizacion.estado) {
      'approved' => AppTheme.success,
      'cancelled' => AppTheme.danger,
      _ => AppTheme.amber,
    };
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
                  cotizacion.proyecto ?? cotizacion.cliente ?? 'Cotización',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
              GlassChip(
                label: cotizacion.estadoLabel,
                color: color,
                textColor: color,
                fontSize: 10,
              ),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.roseMuted,
                tooltip: 'Borrar',
                onPressed: onEliminar,
              ),
            ],
          ),
          Text(
            [
              if (cotizacion.cliente != null) cotizacion.cliente!,
              '${cotizacion.items.length} renglón(es)',
              if (cotizacion.creadaEn != null) formatDate(cotizacion.creadaEn),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  formatMoney(cotizacion.total),
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.sand,
                  ),
                ),
              ),
              if (onConvertir != null)
                SizedBox(
                  width: 170,
                  child: GlassButton(
                    label: 'Convertir en venta',
                    icon: Icons.payments_outlined,
                    primary: true,
                    fontSize: 12.5,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    onPressed: onConvertir,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProductoHardwareCard extends StatelessWidget {
  const _ProductoHardwareCard({
    required this.producto,
    required this.onSurtir,
    required this.onAgregar,
    this.anaquelNombre,
    this.onAsignarAnaquel,
  });

  final Producto producto;
  final VoidCallback onSurtir;
  final VoidCallback onAgregar;
  final String? anaquelNombre;
  final VoidCallback? onAsignarAnaquel;

  @override
  Widget build(BuildContext context) {
    final bajo =
        producto.minimo != null && producto.cantidad <= producto.minimo!;
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: bajo
          ? AppTheme.danger.withValues(alpha: 0.55)
          : AppTheme.glassBorder,
      gradient: LinearGradient(
        colors: bajo
            ? [AppTheme.danger.withValues(alpha: 0.12), const Color(0xB31F3B40)]
            : const [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  producto.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  [
                    if ((producto.marca ?? '').isNotEmpty) producto.marca!,
                    if ((producto.medida ?? '').isNotEmpty) producto.medida!,
                    if ((producto.ubicacion ?? '').isNotEmpty)
                      producto.ubicacion!,
                    if ((anaquelNombre ?? '').isNotEmpty)
                      'Anaquel: $anaquelNombre',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppTheme.mint),
                ),
                Text(
                  '${producto.cantidad.toStringAsFixed(producto.cantidad % 1 == 0 ? 0 : 2)} ${producto.unidad}'
                  '${bajo ? ' · ¡resurtir!' : ''}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: bajo ? AppTheme.danger : AppTheme.mint,
                  ),
                ),
              ],
            ),
          ),
          Text(
            formatMoney(producto.precioVenta),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppTheme.sand,
            ),
          ),
          const SizedBox(width: 6),
          if (onAsignarAnaquel != null)
            GlassIconButton(
              icon: Icons.storage_rounded,
              size: 34,
              iconSize: 17,
              color: AppTheme.accentActual,
              tooltip: 'Asignar anaquel',
              onPressed: onAsignarAnaquel,
            ),
          GlassIconButton(
            icon: Icons.add_box_outlined,
            size: 34,
            iconSize: 17,
            color: AppTheme.mint,
            tooltip: 'Surtir +1',
            onPressed: onSurtir,
          ),
          GlassIconButton(
            icon: Icons.add_shopping_cart_rounded,
            size: 34,
            iconSize: 17,
            color: AppTheme.sand,
            tooltip: 'Agregar a la venta',
            onPressed: onAgregar,
          ),
        ],
      ),
    );
  }
}

class _AnaquelChip extends StatelessWidget {
  const _AnaquelChip({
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
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accentActual
                : AppTheme.glassSurface.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppTheme.accentActual : AppTheme.glassBorder,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? AppTheme.onAccentActual : AppTheme.ivory,
            ),
          ),
        ),
      ),
    );
  }
}

class _ElegirAnaquelDialog extends StatelessWidget {
  const _ElegirAnaquelDialog({required this.anaqueles, this.actual});

  final List<Anaquel> anaqueles;
  final String? actual;

  static Future<String?> show(
    BuildContext context, {
    required List<Anaquel> anaqueles,
    String? actual,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) =>
          _ElegirAnaquelDialog(anaqueles: anaqueles, actual: actual),
    );
  }

  Widget _opcion(
    BuildContext context,
    String label,
    bool selected,
    String valor,
  ) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).pop(valor),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: selected ? AppTheme.accentActual : AppTheme.mint,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: const Text('Asignar anaquel'),
      content: SizedBox(
        width: 360,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              _opcion(context, 'Sin anaquel', (actual ?? '').isEmpty, ''),
              for (final anaquel in anaqueles)
                _opcion(
                  context,
                  anaquel.nombre,
                  actual == anaquel.id,
                  anaquel.id,
                ),
              if (anaqueles.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Aún no hay anaqueles. Créalos con el botón "Anaqueles".',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.mint),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
      ],
    );
  }
}

class _GestorAnaquelesDialog extends StatefulWidget {
  const _GestorAnaquelesDialog({required this.api, required this.anaqueles});

  final ApiService api;
  final List<Anaquel> anaqueles;

  static Future<List<Anaquel>?> show(
    BuildContext context, {
    required ApiService api,
    required List<Anaquel> anaqueles,
  }) {
    return showDialog<List<Anaquel>>(
      context: context,
      builder: (_) => _GestorAnaquelesDialog(api: api, anaqueles: anaqueles),
    );
  }

  @override
  State<_GestorAnaquelesDialog> createState() => _GestorAnaquelesDialogState();
}

class _GestorAnaquelesDialogState extends State<_GestorAnaquelesDialog> {
  final _nuevo = TextEditingController();
  late List<Anaquel> _lista;
  bool _ocupado = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lista = List<Anaquel>.from(widget.anaqueles);
  }

  @override
  void dispose() {
    _nuevo.dispose();
    super.dispose();
  }

  void _ordenar() {
    _lista.sort(
      (a, b) => a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()),
    );
  }

  Future<void> _agregar() async {
    final nombre = _nuevo.text.trim();
    if (nombre.isEmpty) {
      setState(() => _error = 'Escribe el nombre del anaquel.');
      return;
    }
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final creado = await widget.api.crearAnaquel(nombre);
      if (!mounted) return;
      setState(() {
        _lista = [..._lista, creado];
        _ordenar();
        _nuevo.clear();
        _ocupado = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _ocupado = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo crear el anaquel.';
        _ocupado = false;
      });
    }
  }

  Future<void> _renombrar(Anaquel anaquel) async {
    final controlador = TextEditingController(text: anaquel.nombre);
    final nuevo = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('Renombrar anaquel'),
        content: GlassTextField(
          controller: controlador,
          hint: 'Nombre del anaquel',
          icon: Icons.edit_outlined,
          autofocus: true,
          onSubmitted: (valor) => Navigator.of(context).pop(valor),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controlador.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controlador.dispose();
    final limpio = (nuevo ?? '').trim();
    if (limpio.isEmpty || limpio == anaquel.nombre || !mounted) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final actualizado = await widget.api.actualizarAnaquel(
        anaquel.id,
        limpio,
      );
      if (!mounted) return;
      setState(() {
        final i = _lista.indexWhere((a) => a.id == actualizado.id);
        if (i >= 0) _lista[i] = actualizado;
        _ordenar();
        _ocupado = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _ocupado = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo renombrar el anaquel.';
        _ocupado = false;
      });
    }
  }

  Future<void> _eliminar(Anaquel anaquel) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Borrar anaquel?'),
        content: Text(
          'Los productos de "${anaquel.nombre}" se conservan, pero quedarán '
          'sin anaquel.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sí, borrar'),
          ),
        ],
      ),
    );
    if (confirmar != true || !mounted) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      await widget.api.eliminarAnaquel(anaquel.id);
      if (!mounted) return;
      setState(() {
        _lista.removeWhere((a) => a.id == anaquel.id);
        _ocupado = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _ocupado = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo borrar el anaquel.';
        _ocupado = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Row(
        children: [
          Icon(Icons.storage_rounded, color: AppTheme.accentActual, size: 22),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Anaqueles / Secciones',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          GlassIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Cerrar',
            onPressed: () => Navigator.of(context).pop(_lista),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.58,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null) ...[
                GlassErrorBox(message: _error!),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: GlassTextField(
                      controller: _nuevo,
                      hint: 'Nuevo anaquel (ej. Plomería)',
                      icon: Icons.add_rounded,
                      textInputAction: TextInputAction.done,
                      enabled: !_ocupado,
                      onSubmitted: (_) => _agregar(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    height: 48,
                    child: GlassButton(
                      label: 'Agregar',
                      icon: Icons.add_rounded,
                      primary: true,
                      fontSize: 13,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      loading: _ocupado,
                      onPressed: _ocupado ? null : _agregar,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: _lista.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 18),
                        child: Text(
                          'Aún no hay anaqueles. Crea el primero para '
                          'organizar tu inventario por secciones.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: AppTheme.mint),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _lista.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          color: AppTheme.glassBorder,
                        ),
                        itemBuilder: (context, index) {
                          final anaquel = _lista[index];
                          return ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    anaquel.nombre,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.ivory,
                                    ),
                                  ),
                                ),
                                GlassIconButton(
                                  icon: Icons.edit_outlined,
                                  size: 36,
                                  iconSize: 18,
                                  color: AppTheme.sand,
                                  tooltip: 'Renombrar',
                                  onPressed: _ocupado
                                      ? null
                                      : () => _renombrar(anaquel),
                                ),
                                GlassIconButton(
                                  icon: Icons.delete_outline_rounded,
                                  size: 36,
                                  iconSize: 18,
                                  color: AppTheme.roseMuted,
                                  tooltip: 'Borrar',
                                  onPressed: _ocupado
                                      ? null
                                      : () => _eliminar(anaquel),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(_lista),
          child: const Text('Listo'),
        ),
      ],
    );
  }
}

/// Crea una cotización eligiendo productos del inventario.
class _NuevaCotizacionDialog extends StatefulWidget {
  const _NuevaCotizacionDialog({required this.api, required this.productos});

  final ApiService api;
  final List<Producto> productos;

  static Future<Cotizacion?> show(
    BuildContext context, {
    required ApiService api,
    required List<Producto> productos,
  }) {
    return showDialog<Cotizacion>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _NuevaCotizacionDialog(api: api, productos: productos),
    );
  }

  @override
  State<_NuevaCotizacionDialog> createState() => _NuevaCotizacionDialogState();
}

class _NuevaCotizacionDialogState extends State<_NuevaCotizacionDialog> {
  final _cliente = TextEditingController();
  final _telefono = TextEditingController();
  final _proyecto = TextEditingController();
  final _busqueda = TextEditingController();

  final List<CotizacionItem> _items = <CotizacionItem>[];
  bool _guardando = false;
  String? _error;

  @override
  void dispose() {
    _cliente.dispose();
    _telefono.dispose();
    _proyecto.dispose();
    _busqueda.dispose();
    super.dispose();
  }

  List<Producto> get _filtrados {
    final term = _busqueda.text.trim().toLowerCase();
    if (term.isEmpty) return widget.productos.take(20).toList();
    return widget.productos
        .where(
          (p) =>
              p.nombre.toLowerCase().contains(term) ||
              (p.codigoBarras ?? '').toLowerCase().contains(term) ||
              (p.marca ?? '').toLowerCase().contains(term),
        )
        .take(20)
        .toList();
  }

  double get _total =>
      _items.fold<double>(0, (suma, item) => suma + item.importe);

  void _agregar(Producto producto) {
    final index = _items.indexWhere((i) => i.itemId == producto.id);
    setState(() {
      if (index >= 0) {
        final actual = _items[index];
        _items[index] = CotizacionItem(
          itemId: actual.itemId,
          nombre: actual.nombre,
          medida: actual.medida,
          cantidad: actual.cantidad + 1,
          unidad: actual.unidad,
          precioUnitario: actual.precioUnitario,
        );
      } else {
        _items.add(
          CotizacionItem(
            itemId: producto.id,
            nombre: producto.nombre,
            medida: producto.medida,
            cantidad: 1,
            unidad: producto.unidad,
            precioUnitario: producto.precioVenta,
          ),
        );
      }
    });
  }

  void _ajustar(CotizacionItem item, double delta) {
    final index = _items.indexOf(item);
    if (index < 0) return;
    final nueva = item.cantidad + delta;
    setState(() {
      if (nueva <= 0) {
        _items.removeAt(index);
      } else {
        _items[index] = CotizacionItem(
          itemId: item.itemId,
          nombre: item.nombre,
          medida: item.medida,
          cantidad: nueva,
          unidad: item.unidad,
          precioUnitario: item.precioUnitario,
        );
      }
    });
  }

  Future<void> _guardar() async {
    if (_items.isEmpty) {
      setState(() => _error = 'Agrega al menos un producto.');
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final creada = await widget.api.crearCotizacion(
        cliente: _cliente.text.trim().isEmpty ? null : _cliente.text.trim(),
        telefono: _telefono.text.trim().isEmpty ? null : _telefono.text.trim(),
        proyecto: _proyecto.text.trim().isEmpty ? null : _proyecto.text.trim(),
        items: _items,
      );
      if (!mounted) return;
      Navigator.of(context).pop(creada);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo guardar la cotización.');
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
                        'Nueva cotización',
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
                Row(
                  children: [
                    Expanded(
                      child: GlassTextField(
                        controller: _cliente,
                        hint: 'Cliente',
                        icon: Icons.person_outline_rounded,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GlassTextField(
                        controller: _telefono,
                        hint: 'Teléfono',
                        icon: Icons.phone_outlined,
                        keyboardType: TextInputType.phone,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _proyecto,
                  hint: 'Proyecto (ej. Casa Don Luis)',
                  icon: Icons.work_outline_rounded,
                ),
                const SizedBox(height: 10),
                GlassTextField(
                  controller: _busqueda,
                  hint: 'Buscar producto para agregar...',
                  icon: Icons.search_rounded,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 170),
                  child: ListView.builder(
                    shrinkWrap: true,
                    addAutomaticKeepAlives: false,
                    itemCount: _filtrados.length,
                    itemBuilder: (context, index) {
                      final producto = _filtrados[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: GlassContainer(
                          onTap: () => _agregar(producto),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          borderRadius: 10,
                          blur: 0,
                          showShadow: false,
                          child: Row(
                            children: [
                              const Icon(
                                Icons.add_circle_outline_rounded,
                                size: 17,
                                color: AppTheme.sand,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${producto.nombre}'
                                  '${(producto.medida ?? '').isEmpty ? '' : ' · ${producto.medida}'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.ivory,
                                  ),
                                ),
                              ),
                              Text(
                                formatMoney(producto.precioVenta),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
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
                if (_items.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  for (final item in _items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${item.nombre} · ${formatMoney(item.precioUnitario)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.ivory,
                              ),
                            ),
                          ),
                          GlassIconButton(
                            icon: Icons.remove_rounded,
                            size: 28,
                            iconSize: 14,
                            onPressed: () => _ajustar(item, -1),
                          ),
                          SizedBox(
                            width: 34,
                            child: Text(
                              item.cantidad.toStringAsFixed(
                                item.cantidad % 1 == 0 ? 0 : 2,
                              ),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.ivory,
                              ),
                            ),
                          ),
                          GlassIconButton(
                            icon: Icons.add_rounded,
                            size: 28,
                            iconSize: 14,
                            onPressed: () => _ajustar(item, 1),
                          ),
                          SizedBox(
                            width: 70,
                            child: Text(
                              formatMoney(item.importe),
                              textAlign: TextAlign.right,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.sand,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'Total: ${formatMoney(_total)}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.sand,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                GlassButton(
                  label: 'Guardar cotización',
                  icon: Icons.save_outlined,
                  primary: true,
                  fontSize: 15.5,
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
