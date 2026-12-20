import 'dart:async';
import '../theme/app_colors.dart';
import '../utils/navigation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/add_product_dialog.dart';
import '../dialogs/backup_dialog.dart';
import '../dialogs/checkout_dialog.dart';
import '../dialogs/create_category_dialog.dart';
import '../dialogs/edit_product_dialog.dart';
import '../dialogs/express_scan_dialog.dart';
import '../dialogs/price_scan_dialog.dart';
import '../dialogs/remove_product_dialog.dart';
import '../models/cuenta.dart';
import '../models/deudor.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../services/category_service.dart';
import '../services/offline_queue.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/category_dropdown.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/product_card.dart';
import '../widgets/scan_button.dart';
import 'deudores_screen.dart';
import 'empleados_screen.dart';
import 'login_screen.dart';
import 'reportes_dashboard_screen.dart';

/// Pantalla 2: dashboard de una sola vista con búsqueda, acciones y grid.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.api});

  /// Cliente opcional (pruebas); en producción se crea uno propio.
  final ApiService? api;

  static Route<void> route() {
    return instantRoute<void>(const DashboardScreen());
  }

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final ApiService _api;
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _ajustando = <String>{};
  final Cuenta _cuenta = Cuenta();

  /// Conserva la posición del inventario entre rebuilds y navegación.
  final ScrollController _inventoryScroll = ScrollController();

  List<Producto> _productos = [];
  Timer? _debounce;
  Timer? _syncTimer;
  int _requestId = 0;

  bool _cargando = true;
  bool _buscando = false;
  bool _saliendo = false;
  bool _soloPendientes = false;
  String? _categoriaFiltro;
  int _pendientesCount = 0;
  int _limite = 50;
  bool _hayMas = false;
  String? _error;
  late String _tienda;
  ScreenTheme _theme = ScreenTheme.dashboardFallback;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _tienda = ApiConfig.tienda ?? 'Mi Tienda';
    // Catálogo de categorías: caché local + refresco en segundo plano.
    unawaited(CategoryService.instance.ensureLoaded(_api));
    // Sube lo pendiente al abrir y reintenta cada 30 s si no hay conexión.
    unawaited(OfflineQueue.instance.init(_api));
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (OfflineQueue.instance.pendientes.value > 0) {
        unawaited(OfflineQueue.instance.sync(_api));
      }
    });
    _cargarTema();
    _cargar();
  }

  Future<void> _cargarTema() async {
    final theme = await ScreenTheme.load(
      'assets/config/dashboard_theme.json',
      fallback: ScreenTheme.dashboardFallback,
    );
    if (mounted) {
      setState(() => _theme = theme);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _syncTimer?.cancel();
    _searchController.dispose();
    _inventoryScroll.dispose();
    _api.dispose();
    super.dispose();
  }

  int get _totalUnidades =>
      _productos.fold<int>(0, (total, producto) => total + producto.cantidad);

  Future<void> _cargar({String? q}) async {
    final requestId = ++_requestId;
    final termino = q ?? _searchController.text;
    final primeraCarga = _productos.isEmpty;

    if (primeraCarga) {
      setState(() {
        _cargando = true;
        _error = null;
      });
    } else {
      setState(() {
        _buscando = true;
        _error = null;
      });
    }

    try {
      final conFiltros =
          termino.isNotEmpty || _soloPendientes || _categoriaFiltro != null;
      final productos = await _api.getProductos(
        q: termino,
        soloPendientes: _soloPendientes,
        category: _categoriaFiltro,
        // Sin filtros se pagina de 50 en 50; con filtros vienen todos.
        limit: conFiltros ? null : _limite,
      );
      if (!mounted || requestId != _requestId) {
        return;
      }
      // Conteo discreto de productos pendientes de precio.
      var pendientes = 0;
      if (_soloPendientes || _categoriaFiltro != null || termino.isNotEmpty) {
        try {
          pendientes = (await _api.getProductos(soloPendientes: true)).length;
        } catch (_) {
          pendientes = 0;
        }
      } else {
        pendientes = productos.where((item) => item.faltaPrecio).length;
      }
      if (!mounted || requestId != _requestId) {
        return;
      }
      setState(() {
        _productos = productos;
        _pendientesCount = pendientes;
        _hayMas = !conFiltros && productos.length >= _limite;
        _cargando = false;
        _buscando = false;
        _error = null;
      });
    } on ApiException catch (error) {
      if (!mounted || requestId != _requestId) {
        return;
      }
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
        return;
      }
      final habiaProductos = _productos.isNotEmpty;
      setState(() {
        _error = error.message;
        _cargando = false;
        _buscando = false;
      });
      if (habiaProductos) {
        _snack(error.message);
      }
    } catch (_) {
      if (!mounted || requestId != _requestId) {
        return;
      }
      final habiaProductos = _productos.isNotEmpty;
      final mensaje = 'No se pudo cargar el inventario. Revisa la API.';
      setState(() {
        _error = mensaje;
        _cargando = false;
        _buscando = false;
      });
      if (habiaProductos) {
        _snack(mensaje);
      }
    }
  }

  Future<void> _refrescar() => _cargar(q: _searchController.text);

  /// Pide la siguiente página de 50 productos (solo sin filtros).
  Future<void> _cargarMas() async {
    setState(() => _limite += 50);
    await _cargar(q: _searchController.text);
  }

  void _onBuscar(String value) {
    _debounce?.cancel();
    // Debounce 280 ms: no se consulta al backend en cada tecla.
    _debounce = Timer(const Duration(milliseconds: 280), () {
      if (mounted) {
        _cargar(q: value);
      }
    });
  }

  void _limpiarBusqueda() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {});
    _cargar(q: '');
  }

  Future<void> _ajustar(Producto producto, int delta) async {
    if (_ajustando.contains(producto.id)) {
      return;
    }
    if (delta < 0 && producto.sinStock) {
      _snack('${producto.nombre} no tiene existencias para quitar.');
      return;
    }

    setState(() => _ajustando.add(producto.id));
    try {
      final actualizado = await _api.ajustarStock(producto.id, delta);
      if (!mounted) {
        return;
      }
      setState(() {
        final index = _productos.indexWhere((item) => item.id == producto.id);
        if (index >= 0) {
          _productos[index] = actualizado;
        }
        _cuenta.sincronizar(actualizado);
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
      } else {
        _snack(error.message);
        if (error.statusCode == 404) {
          await _cargar(q: _searchController.text);
        }
      }
    } catch (_) {
      if (mounted) {
        _snack('No se pudo ajustar el stock.');
      }
    } finally {
      if (mounted) {
        setState(() => _ajustando.remove(producto.id));
      }
    }
  }

  Future<void> _abrirAgregar() async {
    final creado = await AddProductDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || creado == null) {
      return;
    }
    _snack('${creado.nombre} agregado al inventario.');
    await _cargar(q: _searchController.text);
  }

  Future<void> _abrirQuitar() async {
    final mensaje = await RemoveProductDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || mensaje == null) {
      return;
    }
    _snack(mensaje);
    await _cargar(q: _searchController.text);
    await _sincronizarCuenta();
  }

  /// Alta Rápida: escáner continuo + nombre del producto.
  Future<void> _abrirAltaRapida() async {
    final resultado = await ExpressScanDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted) {
      return;
    }
    final cambiados = resultado?.productos ?? const <Producto>[];
    if (cambiados.isEmpty) {
      return;
    }
    setState(() {
      for (final producto in cambiados) {
        final index = _productos.indexWhere((item) => item.id == producto.id);
        if (index >= 0) {
          if (_coincideFiltros(producto)) {
            _productos[index] = producto;
          } else {
            _productos.removeAt(index);
          }
        } else if (_coincideFiltros(producto)) {
          // Se agrega al final para no desplazar el contenido visible.
          _productos.add(producto);
        }
        _cuenta.sincronizar(producto);
      }
    });
  }

  /// Agrega un producto del inventario a la cuenta de cobro actual.
  void _agregarACuenta(Producto producto) {
    if (producto.faltaPrecio) {
      _snack('${producto.nombre} no tiene precio. Edítalo primero.');
      return;
    }
    _cuenta.agregar(producto, metodo: 'search');
    setState(() {});
    _snack(
      '${producto.nombre} agregado a la cuenta · '
      '${formatMoney(_cuenta.total)} en total.',
      actionLabel: 'Cobrar',
      onAction: _abrirCobrar,
    );
  }

  /// Cambia la categoría de un producto desde su tarjeta, sin recargar.
  Future<void> _cambiarCategoria(Producto producto, String nueva) async {
    final limpia = nueva.trim();
    if (limpia.isEmpty ||
        limpia.toLowerCase() == producto.categoria.trim().toLowerCase()) {
      return;
    }
    try {
      final actualizado = await _api.actualizarProducto(
        producto.id,
        categoria: limpia,
      );
      if (!mounted) {
        return;
      }
      final filtro = _categoriaFiltro?.trim().toLowerCase();
      setState(() {
        final index = _productos.indexWhere((item) => item.id == producto.id);
        final sigueEnFiltro =
            filtro == null ||
            filtro == actualizado.categoria.trim().toLowerCase();
        if (index >= 0) {
          if (sigueEnFiltro) {
            _productos[index] = actualizado;
          } else {
            // Sale de la vista filtrada sin recargar toda la lista.
            _productos.removeAt(index);
          }
        }
        _cuenta.sincronizar(actualizado);
      });
      _snack('Movido a ${actualizado.categoria}');
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
      } else {
        _snack(error.message);
      }
    } catch (_) {
      if (mounted) {
        _snack('No se pudo cambiar la categoría.');
      }
    }
  }

  /// Crea una categoría desde el menú de la tarjeta y la asigna al producto.
  Future<void> _crearCategoriaPara(Producto producto) async {
    final creada = await CreateCategoryDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || creada == null) {
      return;
    }
    await _cambiarCategoria(producto, creada);
  }

  /// Evalúa en memoria si un producto sigue visible con los filtros activos.
  bool _coincideFiltros(Producto producto) {
    if (_soloPendientes && !producto.faltaPrecio) {
      return false;
    }
    final categoria = _categoriaFiltro?.trim().toLowerCase();
    if (categoria != null &&
        producto.categoria.trim().toLowerCase() != categoria) {
      return false;
    }
    final termino = _searchController.text.trim().toLowerCase();
    if (termino.isNotEmpty) {
      final texto =
          '${producto.nombre} ${producto.codigoBarras ?? ''} '
                  '${producto.categoria} ${producto.especificacionesTexto}'
              .toLowerCase();
      if (!texto.contains(termino)) {
        return false;
      }
    }
    return true;
  }

  /// Edición completa de un producto desde el inventario.
  Future<void> _editar(Producto producto) async {
    final actualizado = await EditProductDialog.show(
      context,
      api: _api,
      producto: producto,
      theme: _theme,
    );
    if (!mounted || actualizado == null) {
      return;
    }
    // Sólo se reemplaza el elemento en memoria: recargar la lista (o mostrar
    // un loader) colapsa el contenido y regresa el scroll al inicio.
    setState(() {
      final index = _productos.indexWhere((item) => item.id == actualizado.id);
      if (index >= 0) {
        if (_coincideFiltros(actualizado)) {
          _productos[index] = actualizado;
        } else {
          _productos.removeAt(index);
        }
      }
      _cuenta.sincronizar(actualizado);
    });
    _snack('${actualizado.nombre} actualizado.');
  }

  /// Consulta rápida de precio con el escáner del buscador.
  Future<void> _abrirEscaner() async {
    final result = await PriceScanDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || result == null) {
      return;
    }

    final producto = result.producto;
    final agregado =
        result.accion == PriceScanAction.agregarCuenta && producto != null;

    // Producto nuevo: se inserta en memoria (sin recargar la lista).
    if (result.productoCreado && producto != null) {
      setState(() {
        if (!_productos.any((item) => item.id == producto.id)) {
          _productos.add(producto);
        }
        _cuenta.sincronizar(producto);
      });
    }

    if (agregado) {
      final cantidad = result.cantidad < 1 ? 1 : result.cantidad;
      _cuenta.agregar(producto, cantidad: cantidad);
      setState(() {});
      _snack(
        '$cantidad × ${producto.nombre} agregado a la cuenta · '
        '${formatMoney(_cuenta.total)} en total.',
        actionLabel: 'Cobrar',
        onAction: _abrirCobrar,
      );
      return;
    }

    if (result.productoCreado) {
      _snack('Producto registrado en el inventario.');
    }
  }

  /// Abre la cuenta de cobro con el escáner continuo.
  Future<void> _abrirCobrar() async {
    final result = await CheckoutDialog.show(
      context,
      api: _api,
      theme: _theme,
      cuenta: _cuenta,
    );
    if (!mounted) {
      return;
    }
    setState(() {});

    final factura = result?.factura;
    if (factura != null) {
      _snack(
        'Venta cobrada: ${factura.folio} · ${formatMoney(factura.total)}.',
      );
    }

    if (factura != null || (result?.inventarioCambiado ?? false)) {
      await _cargar(q: _searchController.text);
    }
  }

  /// Abre la gestión de empleados (solo dueño).
  Future<void> _abrirEmpleados() async {
    await Navigator.of(context).push(EmpleadosScreen.route());
  }

  /// Abre la sección de respaldo y exportación de datos.
  Future<void> _abrirRespaldo() async {
    await BackupDialog.show(context, api: _api, theme: _theme);
  }

  /// Abre Fiado / Deudores con los productos del carrito actual.
  Future<void> _abrirDeudores() async {
    final carrito = _cuenta.items
        .map(
          (item) => DeudorItem(
            nombre: item.producto.nombre,
            cantidad: item.cantidad,
            precio: item.isFreeItem ? item.subtotal : item.producto.precioVenta,
          ),
        )
        .toList();
    await Navigator.of(context).push(DeudoresScreen.route(carrito: carrito));
  }

  /// Abre la pantalla de ganancias y cortes; al volver refresca el stock.
  Future<void> _abrirReportes() async {
    await Navigator.of(context).push(ReportesDashboardScreen.route());
    if (!mounted) {
      return;
    }
    await _cargar(q: _searchController.text);
  }

  /// Refresca los renglones de la cuenta con los datos más recientes.
  Future<void> _sincronizarCuenta() async {
    if (_cuenta.vacia) {
      return;
    }
    try {
      final productos = await _api.getProductos(limit: 500);
      if (!mounted) {
        return;
      }
      final porId = <String, Producto>{
        for (final producto in productos) producto.id: producto,
      };
      for (final item in _cuenta.items.toList()) {
        // Productos libres / a granel no están en inventario: no se quitan.
        if (item.isFreeItem) {
          continue;
        }
        final actual = porId[item.producto.id];
        if (actual == null) {
          _cuenta.quitar(item);
        } else {
          _cuenta.sincronizar(actual);
        }
      }
      setState(() {});
    } catch (_) {
      // Si la API no responde, la cuenta se conserva tal cual está.
    }
  }

  void _manejarSesionExpirada() {
    if (_saliendo) {
      return;
    }
    _cerrarSesion(expirada: true);
  }

  Future<void> _cerrarSesion({bool expirada = false}) async {
    if (_saliendo) {
      return;
    }
    setState(() => _saliendo = true);
    await ApiConfig.clearSession();
    if (!mounted) {
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      LoginScreen.route(
        mensaje: expirada ? 'Tu sesión expiró. Inicia sesión de nuevo.' : null,
      ),
      (route) => false,
    );
  }

  void _snack(String message, {String? actionLabel, VoidCallback? onAction}) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: actionLabel != null && onAction != null
              ? SnackBarAction(label: actionLabel, onPressed: onAction)
              : null,
        ),
      );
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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final desktop = constraints.maxWidth >= 900;
              final short = constraints.maxHeight < 560;
              final horizontalPadding = desktop ? 24.0 : 14.0;

              // ---------------- Desktop: paneles fijos con scroll interno ----
              if (desktop) {
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    14,
                    horizontalPadding,
                    20,
                  ),
                  child: Column(
                    children: [
                      _buildTopBar(),
                      const SizedBox(height: 18),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              width: 302,
                              child: _buildActionPanel(dense: short),
                            ),
                            const SizedBox(width: 18),
                            Expanded(child: _buildProductsPanel(dense: short)),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }

              // ---------------- Móvil: scroll unificado de toda la página ----
              return SingleChildScrollView(
                key: const PageStorageKey<String>('inventory_scroll_view'),
                controller: _inventoryScroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  horizontalPadding,
                  14,
                  horizontalPadding,
                  32, // padding inferior para no recortar nada
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTopBar(),
                    const SizedBox(height: 12),
                    _buildActionPanel(horizontal: true, dense: short),
                    const SizedBox(height: 12),
                    _buildProductsPanel(dense: short, scrollWithPage: true),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      borderRadius: 20,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // La barra completa (marca + cortes + cuenta + respaldo + salir)
          // necesita ~900 px; debajo se apila en dos filas.
          final compact = constraints.maxWidth < 900;

          final brand = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const GlassIcon(
                icon: Icons.nightlight_round, // luna creciente
                size: 46,
                iconSize: 22,
                color: AppTheme.sand, // arena lunar #D8BCA8
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _tienda,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: AppTheme.ivory,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Quién está en turno: "Dueño" o "Cajero: Ana".
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.sand.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: AppTheme.sand.withValues(alpha: 0.40),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.badge_outlined,
                                  size: 10,
                                  color: AppTheme.sand,
                                ),
                                const SizedBox(width: 3),
                                Flexible(
                                  child: Text(
                                    ApiConfig.isOwner
                                        ? 'Dueño'
                                        : 'Cajero: ${ApiConfig.employeeName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppTheme.sand,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );

          final cuentaChip = Tooltip(
            message: 'Abrir cuenta de cobro',
            child: _buildCuentaChip(compact: compact),
          );

          final logout = GlassIconButton(
            icon: Icons.logout_rounded,
            tooltip: 'Cerrar sesión',
            onPressed: _saliendo ? null : _cerrarSesion,
          );

          // Un solo botón de administración agrupa Respaldo y Empleados
          // (menos ancho en móvil, sin BackdropFilter).
          final adminMenu = ApiConfig.isOwner
              ? PopupMenuButton<String>(
                  tooltip: 'Administración',
                  padding: EdgeInsets.zero,
                  color: const Color(0xF21C3D42),
                  elevation: 8,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppTheme.glassBorder),
                  ),
                  onSelected: (valor) {
                    if (valor == 'empleados') {
                      _abrirEmpleados();
                    } else if (valor == 'respaldo') {
                      _abrirRespaldo();
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem<String>(
                      value: 'empleados',
                      height: 44,
                      child: Row(
                        children: [
                          Icon(
                            Icons.badge_outlined,
                            size: 18,
                            color: AppTheme.sand,
                          ),
                          SizedBox(width: 8),
                          Text('Empleados', style: TextStyle(fontSize: 14)),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      value: 'respaldo',
                      height: 44,
                      child: Row(
                        children: [
                          Icon(
                            Icons.backup_outlined,
                            size: 18,
                            color: AppTheme.sand,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Respaldo de Datos',
                            style: TextStyle(fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                  ],
                  child: GlassIcon(
                    icon: Icons.settings_outlined,
                    size: 44,
                    iconSize: 22,
                    color: AppTheme.sand,
                  ),
                )
              : null;

          // Botón grande de acceso a la segunda pantalla de cortes.
          // El cajero no puede ver cortes ni totales (solo el dueño).
          final reportes = ApiConfig.isOwner
              ? SizedBox(
                  height: 56,
                  child: GlassButton(
                    label: 'Ver Ganancias / Cortes',
                    icon: Icons.bar_chart_rounded,
                    primary: true,
                    expanded: false,
                    onPressed: _saliendo ? null : _abrirReportes,
                  ),
                )
              : const SizedBox.shrink();

          if (compact) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(child: brand),
                    const SizedBox(width: 8),
                    cuentaChip,
                    if (adminMenu != null) ...[
                      const SizedBox(width: 8),
                      adminMenu,
                    ],
                    const SizedBox(width: 8),
                    logout,
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: reportes),
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: brand),
              const SizedBox(width: 16),
              reportes,
              const SizedBox(width: 10),
              cuentaChip,
              if (adminMenu != null) ...[const SizedBox(width: 10), adminMenu],
              const SizedBox(width: 10),
              logout,
            ],
          );
        },
      ),
    );
  }

  Widget _buildCuentaChip({bool compact = false}) {
    return ValueListenableBuilder<int>(
      valueListenable: _cuenta.revision,
      builder: (context, _, _) => _buildCuentaChipBody(compact: compact),
    );
  }

  Widget _buildCuentaChipBody({bool compact = false}) {
    final vacia = _cuenta.vacia;
    final color = vacia ? AppTheme.mint : AppTheme.emeraldGlow;
    return GlassContainer(
      onTap: _abrirCobrar,
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 13, vertical: 8),
      borderRadius: 14,
      showShadow: false,
      borderColor: color.withValues(alpha: vacia ? 0.20 : 0.55),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          color.withValues(alpha: vacia ? 0.08 : 0.22),
          color.withValues(alpha: 0.04),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassIcon(
            icon: Icons.shopping_cart_outlined,
            size: compact ? 34 : 38,
            iconSize: compact ? 17 : 18,
            color: color,
          ),
          SizedBox(width: compact ? 7 : 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                vacia ? 'Cuenta' : 'Cuenta · ${_cuenta.unidades}',
                style: TextStyle(
                  fontSize: compact ? 9.5 : 10,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.mint.withValues(alpha: 0.80),
                ),
              ),
              const SizedBox(height: 1),
              Text(
                formatMoney(_cuenta.total),
                style: TextStyle(
                  fontSize: compact ? 13 : 15,
                  fontWeight: FontWeight.w800,
                  color: vacia ? AppTheme.mint : AppTheme.ivory,
                  letterSpacing: -0.2,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionPanel({bool horizontal = false, bool dense = false}) {
    final altaRapida = _ActionTile(
      icon: Icons.bolt_rounded,
      title: 'Alta Rápida (Escáner)',
      subtitle: 'Código + nombre, sin precio',
      accent: AppTheme.emeraldGlow,
      onTap: _abrirAltaRapida,
      vertical: horizontal,
      dense: dense,
    );
    final agregar = _ActionTile(
      icon: Icons.add_rounded,
      title: 'Agregar producto',
      subtitle: 'Entrada de inventario',
      accent: AppTheme.mint,
      onTap: _abrirAgregar,
      vertical: horizontal,
      dense: dense,
    );
    // Borrar productos es exclusivo del dueño; el cajero conserva editar.
    final quitar = ApiConfig.isOwner
        ? _ActionTile(
            icon: Icons.remove_rounded,
            title: 'Quitar producto',
            subtitle: 'Ajustar stock o eliminar',
            accent: AppTheme.amber,
            onTap: _abrirQuitar,
            vertical: horizontal,
            dense: dense,
          )
        : null;
    final cobrar = _ActionTile(
      icon: Icons.payments_rounded,
      title: 'Cobrar',
      subtitle: _cuenta.vacia
          ? 'Cuenta y escáner continuo'
          : '${_cuenta.renglones} art. · ${formatMoney(_cuenta.total)}',
      accent: AppTheme.emeraldGlow,
      onTap: _abrirCobrar,
      vertical: horizontal,
      dense: dense,
    );
    final fiado = _ActionTile(
      icon: Icons.account_balance_wallet_outlined,
      title: 'Fiado / Deudores',
      subtitle: 'Quién debe y sus abonos',
      accent: AppTheme.sand,
      onTap: _abrirDeudores,
      vertical: horizontal,
      dense: dense,
    );

    return GlassContainer(
      padding: EdgeInsets.all(dense ? 10 : 16),
      borderRadius: 20,
      child: Column(
        mainAxisSize: horizontal ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!horizontal && !dense) ...[
            Row(
              children: [
                const GlassIcon(
                  icon: Icons.touch_app_outlined,
                  size: 38,
                  iconSize: 18,
                  color: AppTheme.emeraldGlow,
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Acciones rápidas',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                      SizedBox(height: 1),
                      Text(
                        'Todo se guarda en Atlas',
                        style: TextStyle(fontSize: 11, color: AppTheme.mint),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          if (horizontal)
            Column(
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: altaRapida),
                      const SizedBox(width: 10),
                      Expanded(child: agregar),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (quitar != null) ...[
                        Expanded(child: quitar),
                        const SizedBox(width: 10),
                      ],
                      Expanded(child: cobrar),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                fiado,
              ],
            )
          else ...[
            altaRapida,
            const SizedBox(height: 12),
            agregar,
            const SizedBox(height: 12),
            if (quitar != null) ...[quitar, const SizedBox(height: 12)],
            cobrar,
            const SizedBox(height: 12),
            fiado,
            if (!dense) ...[
              const Spacer(),
              const SizedBox(height: 14),
              GlassContainer(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                borderRadius: 14,
                showShadow: false,
                child: Row(
                  children: [
                    GlassIcon(
                      icon: Icons.analytics_outlined,
                      size: 36,
                      iconSize: 17,
                      color: AppTheme.stockColor(_totalUnidades > 0 ? 1 : 0),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$_totalUnidades unidades',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.ivory,
                            ),
                          ),
                          Text(
                            'en ${_productos.length} productos',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.mint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// Aviso de movimientos sin subir con acción de sincronizar.
  Widget _buildPendientesBanner() {
    return ValueListenableBuilder<int>(
      valueListenable: OfflineQueue.instance.pendientes,
      builder: (context, pendientes, _) {
        if (pendientes == 0) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xCC334B51),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.glassBorder),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.cloud_off_rounded,
                  size: 16,
                  color: AppTheme.sand,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$pendientes movimiento${pendientes == 1 ? '' : 's'} sin subir',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.sandLight,
                    ),
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: OfflineQueue.instance.sincronizando,
                  builder: (context, sincronizando, _) => TextButton(
                    onPressed: sincronizando
                        ? null
                        : () => unawaited(OfflineQueue.instance.sync(_api)),
                    child: Text(sincronizando ? 'Subiendo...' : 'Sincronizar'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildProductsPanel({
    bool dense = false,
    bool scrollWithPage = false,
  }) {
    return GlassContainer(
      padding: EdgeInsets.all(dense ? 12 : 16),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!dense) ...[
            Row(
              children: [
                const GlassIcon(
                  icon: Icons.grid_view_rounded,
                  size: 38,
                  iconSize: 18,
                  color: AppTheme.emeraldGlow,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Inventario',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                      Text(
                        '$_totalUnidades unidades en existencia',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.mint,
                        ),
                      ),
                    ],
                  ),
                ),
                GlassChip(
                  label: '${_productos.length}',
                  icon: Icons.inventory_2_outlined,
                  color: AppTheme.mint,
                  fontSize: 11,
                ),
                const SizedBox(width: 8),
                GlassIconButton(
                  icon: Icons.refresh_rounded,
                  size: 38,
                  iconSize: 18,
                  tooltip: 'Actualizar inventario',
                  onPressed: _buscando ? null : _refrescar,
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          ValueListenableBuilder<List<String>>(
            valueListenable: CategoryService.instance.categorias,
            builder: (context, categorias, _) => CategoryDropdown(
              value: _soloPendientes
                  ? '__pendientes__'
                  : (_categoriaFiltro ?? '__todas__'),
              hint: 'Todas las categorías',
              icon: Icons.filter_list_rounded,
              onCreate: () =>
                  CreateCategoryDialog.show(context, api: _api, theme: _theme),
              options: [
                const CategoryOption(
                  value: '__todas__',
                  label: 'Todas las categorías',
                ),
                CategoryOption(
                  value: '__pendientes__',
                  label: 'Pendientes de precio',
                  badge: _pendientesCount > 0,
                ),
                for (final categoria in categorias)
                  CategoryOption(value: categoria, label: categoria),
                // El valor activo siempre existe en los items (evita resets).
                if (_categoriaFiltro != null &&
                    !categorias.contains(_categoriaFiltro))
                  CategoryOption(
                    value: _categoriaFiltro!,
                    label: _categoriaFiltro!,
                  ),
              ],
              onChanged: (v) {
                setState(() {
                  if (v == '__todas__') {
                    _categoriaFiltro = null;
                    _soloPendientes = false;
                  } else if (v == '__pendientes__') {
                    _categoriaFiltro = null;
                    _soloPendientes = true;
                  } else {
                    _categoriaFiltro = v;
                    _soloPendientes = false;
                  }
                });
                _cargar(q: _searchController.text);
              },
            ),
          ),
          SizedBox(height: dense ? 6 : 10),
          SizedBox(height: dense ? 6 : 10),
          _buildPendientesBanner(),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 460;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: GlassTextField(
                      controller: _searchController,
                      hint: compact
                          ? 'Buscar producto...'
                          : 'Buscar por nombre, código o categoría...',
                      icon: Icons.search_rounded,
                      onChanged: _onBuscar,
                      suffix: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _searchController,
                        builder: (context, value, _) => value.text.isEmpty
                            ? const SizedBox.shrink()
                            : GlassIconButton(
                                icon: Icons.close_rounded,
                                size: 32,
                                iconSize: 16,
                                tooltip: 'Limpiar búsqueda',
                                onPressed: _limpiarBusqueda,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ScanButton(compact: compact, onPressed: _abrirEscaner),
                ],
              );
            },
          ),
          SizedBox(height: dense ? 6 : 8),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: _buscando ? 1 : 0,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: const LinearProgressIndicator(minHeight: 2),
            ),
          ),
          SizedBox(height: dense ? 6 : 8),
          if (scrollWithPage)
            _buildProductos(scrollWithPage: true)
          else
            Expanded(child: _buildProductos()),
        ],
      ),
    );
  }

  Widget _buildProductos({bool scrollWithPage = false}) {
    if (_cargando && _productos.isEmpty) {
      return scrollWithPage
          ? const SizedBox(
              height: 240,
              child: GlassLoading(message: 'Cargando inventario...'),
            )
          : const GlassLoading(message: 'Cargando inventario...');
    }

    if (_error != null && _productos.isEmpty) {
      final estado = GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _error!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _refrescar,
          ),
        ),
      );
      return scrollWithPage ? SizedBox(height: 300, child: estado) : estado;
    }

    if (_productos.isEmpty) {
      final buscando = _searchController.text.trim().isNotEmpty;
      final estado = GlassEmptyState(
        icon: buscando ? Icons.search_off_rounded : Icons.inventory_2_outlined,
        title: buscando ? 'Sin resultados' : 'Inventario vacío',
        message: buscando
            ? 'No hay productos que coincidan con '
                  '"${_searchController.text.trim()}".'
            : 'Agrega tu primer producto para comenzar a controlar el stock.',
        action: buscando
            ? SizedBox(
                width: 190,
                child: GlassButton(
                  label: 'Limpiar búsqueda',
                  icon: Icons.close_rounded,
                  onPressed: _limpiarBusqueda,
                ),
              )
            : SizedBox(
                width: 210,
                child: GlassButton(
                  label: 'Agregar producto',
                  icon: Icons.add_rounded,
                  primary: true,
                  onPressed: _abrirAgregar,
                ),
              ),
      );
      return scrollWithPage ? SizedBox(height: 300, child: estado) : estado;
    }

    final grilla = RepaintBoundary(
      child: GridView.builder(
        shrinkWrap: scrollWithPage,
        addAutomaticKeepAlives: false,
        scrollCacheExtent: ScrollCacheExtent.pixels(250),
        physics: scrollWithPage
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 2, bottom: 4, right: 2),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 340,
          mainAxisExtent: 304,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: _productos.length,
        itemBuilder: (context, index) {
          final producto = _productos[index];
          final ajustando = _ajustando.contains(producto.id);
          return ProductCard(
            key: ValueKey(producto.id),
            producto: producto,
            ajustando: ajustando,
            onMenos: ajustando || producto.sinStock
                ? null
                : () => _ajustar(producto, -1),
            onMas: ajustando ? null : () => _ajustar(producto, 1),
            onEditar: () => _editar(producto),
            onAgregar: () => _agregarACuenta(producto),
            categorias: CategoryService.instance.categorias.value,
            onCambiarCategoria: (nueva) => _cambiarCategoria(producto, nueva),
            onCrearCategoria: () => _crearCategoriaPara(producto),
          );
        },
      ),
    );

    final botonMas = !_hayMas
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: GlassButton(
              label: 'Cargar más productos',
              icon: Icons.expand_more_rounded,
              onPressed: _buscando ? null : _cargarMas,
            ),
          );

    if (scrollWithPage) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [grilla, ?botonMas],
      );
    }
    return RefreshIndicator(
      onRefresh: _refrescar,
      color: AppTheme.accent,
      backgroundColor: AppTheme.deepSurface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: grilla),
          ?botonMas,
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
    this.vertical = false,
    this.dense = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;
  final bool vertical;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [accent.withValues(alpha: 0.20), accent.withValues(alpha: 0.05)],
    );

    if (vertical) {
      return GlassContainer(
        onTap: onTap,
        padding: EdgeInsets.symmetric(
          horizontal: dense ? 6 : 10,
          vertical: dense ? 8 : 12,
        ),
        borderRadius: 16,
        showShadow: false,
        blur: 0,
        borderColor: accent.withValues(alpha: 0.38),
        gradient: gradient,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlassIcon(
              icon: icon,
              size: dense ? 34 : 42,
              iconSize: dense ? 17 : 21,
              color: accent,
            ),
            SizedBox(height: dense ? 6 : 8),
            Text(
              title,
              textAlign: TextAlign.center,
              maxLines: dense ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: dense ? 11.5 : 12.5,
                fontWeight: FontWeight.w800,
                height: 1.12,
              ),
            ),
          ],
        ),
      );
    }

    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.all(13),
      borderRadius: 16,
      showShadow: false,
      blur: 0,
      borderColor: accent.withValues(alpha: 0.38),
      gradient: gradient,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 210;
          return Row(
            children: [
              GlassIcon(
                icon: icon,
                size: narrow ? 38 : 46,
                iconSize: narrow ? 19 : 23,
                color: accent,
              ),
              SizedBox(width: narrow ? 9 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.3,
                        height: 1.25,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.60),
                      ),
                    ),
                  ],
                ),
              ),
              if (!narrow) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 12,
                  color: AppColors.cautiousBlue.withValues(alpha: 0.45),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
