import 'dart:async';
import 'dart:math' as math;

import '../utils/navigation.dart';
import '../utils/file_picker.dart';

import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import 'package:flutter/rendering.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/add_product_dialog.dart';
import '../dialogs/backup_dialog.dart';
import '../dialogs/checkout_dialog.dart';
import '../dialogs/create_category_dialog.dart';
import '../dialogs/edit_product_dialog.dart';
import '../dialogs/assign_barcode_dialog.dart';
import '../dialogs/confirm_delete_dialog.dart';
import '../dialogs/delete_category_dialog.dart';
import '../dialogs/express_scan_dialog.dart';
import '../dialogs/idioma_region_dialog.dart';
import '../dialogs/onboarding_dialog.dart';
import '../dialogs/pricing_settings_dialog.dart';
import '../dialogs/subscription_modal.dart';
import '../dialogs/price_scan_dialog.dart';
import '../dialogs/remove_product_dialog.dart';
import '../models/cuenta.dart';
import '../models/deudor.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../services/category_service.dart';
import '../services/offline_queue.dart';
import '../services/productos_cache.dart';
import '../services/assistant_bridge.dart';
import '../utils/cambiar_modo.dart';
import '../utils/formatters.dart';
import '../utils/importar_nota_malife.dart';
import '../widgets/glass_button.dart';
import '../widgets/category_dropdown.dart';
import '../widgets/country_ambient_animation.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/marca_icono.dart';
import '../widgets/landscape_background.dart';
import '../widgets/mode_banners.dart';
import '../widgets/product_card.dart';
import '../widgets/responsive_layout.dart';
import '../widgets/scan_button.dart';
import '../widgets/version_badge.dart';
import 'deudores_screen.dart';
import 'food_screen.dart';
import 'hardware_screen.dart';
import 'invoice_scanner_screen.dart';
import 'rancho_screen.dart';
import 'empleados_screen.dart';
import 'login_screen.dart';
import 'proveedores_screen.dart';
import 'reportes_dashboard_screen.dart';
import 'supplier_note_creator_screen.dart';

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
  final FocusNode _searchFocus = FocusNode();
  final Cuenta _cuenta = Cuenta();

  /// Conserva la posición del inventario entre rebuilds y navegación.
  final ScrollController _inventoryScroll = ScrollController();

  /// Secuencia por producto para no aplicar respuestas desordenadas del
  /// ajuste optimista de stock.
  final Map<String, int> _ajustesEnCurso = <String, int>{};

  List<Producto> _productos = [];
  Timer? _debounce;
  Timer? _syncTimer;
  int _requestId = 0;

  bool _cargando = true;
  bool _buscando = false;
  bool _saliendo = false;
  bool _soloPendientes = false;
  bool _soloSinCodigo = false;
  String? _categoriaFiltro;
  int _pendientesCount = 0;
  bool _hayMas = false;
  bool _catalogoCacheado = false;
  bool _checkoutAbierto = false;
  bool _scrollEnCurso = false;
  String? _error;
  late String _tienda;
  ScreenTheme _theme = ScreenTheme.dashboardFallback;

  String get _cacheStoreId => ApiConfig.storeId ?? 'anon';
  String get _cacheBusinessMode => ApiConfig.effectiveBusinessMode;
  static const String _cacheModulo = 'retail';

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _tienda = ApiConfig.nombreVisible;
    // Catálogo en memoria desde el primer frame (sin spinner al abrir).
    _productos =
        ProductosCache.memoria(
          storeId: _cacheStoreId,
          businessMode: _cacheBusinessMode,
          modulo: _cacheModulo,
        )?.toList() ??
        [];
    if (_productos.isNotEmpty) {
      _cargando = false;
      _catalogoCacheado = true;
    }
    unawaited(_api.refrescarSuscripcionEnSilencio());

    // El asistente flotante usa la cuenta y el catálogo de esta pantalla.
    AssistantBridge.instance.registrar(
      this,
      AssistantContexto(
        cuenta: _cuenta,
        catalogo: () => _productos,
        api: _api,
        refrescar: () {
          if (mounted) setState(() {});
        },
        buscar: (texto) {
          _searchController.text = texto;
          _onBuscar(texto);
          _searchFocus.requestFocus();
        },
        abrirCobro: _abrirCobrar,
        modo: ApiConfig.esModoComida ? 'comida' : 'tienda',
      ),
    );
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
    // Guía de 3 tarjetas solo la primera vez.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        OnboardingDialog.mostrarSiEsPrimeraVez(context);
      }
    });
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
    AssistantBridge.instance.desregistrar(this);
    _debounce?.cancel();
    _syncTimer?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    _inventoryScroll.dispose();
    _api.dispose();
    super.dispose();
  }

  int get _totalUnidades =>
      _productos.fold<int>(0, (total, producto) => total + producto.cantidad);

  Future<void> _guardarCache(List<Producto> productos) =>
      ProductosCache.guardar(
        storeId: _cacheStoreId,
        businessMode: _cacheBusinessMode,
        modulo: _cacheModulo,
        productos: productos,
      );

  Future<void> _cacheActualizar(Producto producto) =>
      ProductosCache.actualizarProducto(
        storeId: _cacheStoreId,
        businessMode: _cacheBusinessMode,
        modulo: _cacheModulo,
        producto: producto,
      );

  Future<void> _cacheEliminar(String id) => ProductosCache.eliminarProducto(
    storeId: _cacheStoreId,
    businessMode: _cacheBusinessMode,
    modulo: _cacheModulo,
    productoId: id,
  );

  /// Filtra el catálogo localmente: búsqueda y filtros sin red.
  List<Producto> _aplicarFiltrosLocales(
    List<Producto> catalogo,
    String termino,
  ) {
    final term = termino.trim().toLowerCase();
    return catalogo.where((producto) {
      if (_categoriaFiltro != null && producto.categoria != _categoriaFiltro) {
        return false;
      }
      if (_soloPendientes && !producto.faltaPrecio) return false;
      if (_soloSinCodigo && (producto.barcode ?? '').trim().isNotEmpty) {
        return false;
      }
      if (term.isEmpty) return true;
      return producto.nombre.toLowerCase().contains(term) ||
          (producto.barcode ?? '').toLowerCase().contains(term) ||
          producto.categoria.toLowerCase().contains(term) ||
          producto.especificacionesTexto.toLowerCase().contains(term);
    }).toList();
  }

  Future<void> _cargar({String? q, bool forzarRed = false}) async {
    final requestId = ++_requestId;
    final termino = q ?? _searchController.text;

    // Ruta rápida: catálogo cacheado → cero peticiones de red al abrir o buscar.
    if (!forzarRed) {
      final cache = await ProductosCache.leer(
        storeId: _cacheStoreId,
        businessMode: _cacheBusinessMode,
        modulo: _cacheModulo,
      );
      if (!mounted || requestId != _requestId) return;
      if (cache != null && cache.isNotEmpty) {
        setState(() {
          _productos = _aplicarFiltrosLocales(cache, termino);
          _pendientesCount = cache.where((item) => item.faltaPrecio).length;
          _catalogoCacheado = true;
          _hayMas = false;
          _cargando = false;
          _buscando = false;
          _error = null;
        });
        return;
      }
    }

    if (_productos.isEmpty) {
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
          termino.isNotEmpty ||
          _soloPendientes ||
          _soloSinCodigo ||
          _categoriaFiltro != null;
      final productos = await _api.getProductos(
        q: termino,
        soloPendientes: _soloPendientes,
        category: _categoriaFiltro,
        // Mi Tienda ve su inventario (incluye los productos antiguos).
        modulo: _cacheModulo,
        // Sin filtros se trae el catálogo completo para cachearlo una sola vez.
        limit: conFiltros ? null : ProductosCache.maximoProductos,
      );
      if (!mounted || requestId != _requestId) {
        return;
      }
      final filtrados = _soloSinCodigo
          ? productos.where((p) => (p.barcode ?? '').trim().isEmpty).toList()
          : productos;
      if (!conFiltros) {
        _catalogoCacheado = true;
        unawaited(_guardarCache(productos));
      }
      setState(() {
        _productos = filtrados;
        _pendientesCount = filtrados.where((item) => item.faltaPrecio).length;
        _hayMas = false;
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
      final mensaje = 'No se pudo cargar la lista. Revisa tu internet.';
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

  Future<void> _refrescar() =>
      _cargar(q: _searchController.text, forzarRed: true);

  Future<void> _cargarMas() => _refrescar();

  void _onBuscar(String value) {
    _debounce?.cancel();
    // Debounce para no reconstruir la lista en cada tecla (móvil 2 GB).
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) {
        unawaited(_cargar(q: value));
      }
    });
  }

  void _limpiarBusqueda() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {});
    unawaited(_cargar(q: ''));
  }

  /// Ajusta stock de forma optimista: la tarjeta y la cuenta cambian al
  /// instante en memoria; FastAPI se sincroniza en segundo plano.
  Future<void> _ajustar(Producto producto, int delta) async {
    if (delta < 0 && producto.sinStock) {
      _snack('${producto.nombre} no tiene existencias para quitar.');
      return;
    }
    final index = _productos.indexWhere((item) => item.id == producto.id);
    if (index < 0) return;

    final anterior = _productos[index];
    final seq = (_ajustesEnCurso[producto.id] ?? 0) + 1;
    _ajustesEnCurso[producto.id] = seq;
    final optimista = anterior.copyWith(
      cantidad: math.max(0, anterior.cantidad + delta),
    );
    setState(() {
      _productos[index] = optimista;
      _cuenta.sincronizar(optimista);
    });
    unawaited(_guardarCache(_productos));

    Future<void> revertir() {
      if (!mounted || (_ajustesEnCurso[producto.id] ?? 0) != seq) {
        return Future.value();
      }
      final actualIndex = _productos.indexWhere(
        (item) => item.id == producto.id,
      );
      if (actualIndex < 0) return Future.value();
      final revertido = _productos[actualIndex].copyWith(
        cantidad: math.max(0, _productos[actualIndex].cantidad - delta),
      );
      setState(() {
        _productos[actualIndex] = revertido;
        _cuenta.sincronizar(revertido);
      });
      unawaited(_guardarCache(_productos));
      return Future.value();
    }

    try {
      final actualizado = await _api.ajustarStock(producto.id, delta);
      if (!mounted || (_ajustesEnCurso[producto.id] ?? 0) != seq) {
        return;
      }
      final actualIndex = _productos.indexWhere(
        (item) => item.id == producto.id,
      );
      if (actualIndex >= 0) {
        setState(() {
          _productos[actualIndex] = actualizado;
          _cuenta.sincronizar(actualizado);
        });
        unawaited(_guardarCache(_productos));
      }
    } on ApiException catch (error) {
      await revertir();
      if (!mounted) return;
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
      } else {
        _snack(error.message);
      }
    } catch (_) {
      await revertir();
      if (mounted) {
        _snack('No se pudo ajustar el stock.');
      }
    }
  }

  Future<void> _abrirEscanerNota() =>
      Navigator.of(context).push(InvoiceScannerScreen.route(api: _api));

  Future<void> _importarNotaMalife() async {
    final nota = await importarNotaMalife(context, _api);
    if (!mounted || nota == null) return;
    await Navigator.of(
      context,
    ).push(InvoiceScannerScreen.route(api: _api, inicial: nota));
    if (mounted) await _cargar();
  }

  Future<void> _importarNotaPdf() async {
    final bytes = await elegirArchivoBytes(accept: '.pdf,.json');
    if (bytes == null || !mounted) return;
    final filename = 'nota.pdf';
    final nota = await importarNotaPdf(context, _api, filename, bytes);
    if (!mounted || nota == null) return;
    await Navigator.of(
      context,
    ).push(InvoiceScannerScreen.route(api: _api, inicial: nota));
    if (mounted) await _cargar();
  }

  Future<void> _abrirCreadorNota() =>
      Navigator.of(context).push(SupplierNoteCreatorScreen.route(api: _api));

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
    final eliminados = resultado?.eliminados ?? const <String>[];
    if (cambiados.isEmpty && eliminados.isEmpty) {
      return;
    }
    setState(() {
      for (final id in eliminados) {
        _productos.removeWhere((item) => item.id == id);
        final enCuenta = _cuenta.itemDe(id);
        if (enCuenta != null) _cuenta.quitar(enCuenta);
      }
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
    for (final id in eliminados) {
      unawaited(_cacheEliminar(id));
    }
    for (final producto in cambiados) {
      unawaited(_cacheActualizar(producto));
    }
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
      unawaited(_cacheActualizar(actualizado));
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

  bool _coincideFiltros(Producto producto) {
    if (_soloPendientes && !producto.faltaPrecio) {
      return false;
    }
    if (_soloSinCodigo && (producto.barcode ?? '').trim().isNotEmpty) {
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
          '${producto.nombre} ${producto.barcode ?? ''} '
                  '${producto.categoria} ${producto.especificacionesTexto}'
              .toLowerCase();
      if (!texto.contains(termino)) {
        return false;
      }
    }
    return true;
  }

  /// Escanea y asigna un código de barras a un producto existente.
  Future<void> _asignarCodigo(Producto producto) async {
    final codigo = await AssignBarcodeDialog.show(
      context,
      productoNombre: producto.nombre,
    );
    if (!mounted || codigo == null || codigo.trim().isEmpty) {
      return;
    }
    try {
      final actualizado = await _api.actualizarProducto(
        producto.id,
        barcode: codigo.trim(),
      );
      if (!mounted) return;
      setState(() {
        final index = _productos.indexWhere(
          (item) => item.id == actualizado.id,
        );
        if (index >= 0) {
          if (_coincideFiltros(actualizado)) {
            _productos[index] = actualizado;
          } else {
            _productos.removeAt(index);
          }
        }
        _cuenta.sincronizar(actualizado);
      });
      unawaited(_cacheActualizar(actualizado));
      _snack('Código guardado en ${actualizado.nombre}');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
      } else {
        // 409 u otro error: mostrar mensaje claro (incluye nombre del dueño).
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('No se pudo asignar el código'),
            content: Text(error.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Entendido'),
              ),
            ],
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        _snack('No se pudo guardar el código. Intenta de nuevo.');
      }
    }
  }

  /// Edición completa de un producto desde el inventario.
  Future<void> _editar(Producto producto) async {
    final resultado = await EditProductDialog.show(
      context,
      api: _api,
      producto: producto,
      theme: _theme,
    );
    if (!mounted || resultado == null) {
      return;
    }
    if (resultado.eliminado) {
      _quitarProductoLocal(producto.id);
      _snack('${producto.nombre} eliminado.');
      return;
    }
    final actualizado = resultado.producto;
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
    unawaited(_cacheActualizar(actualizado));
    _snack(
      resultado.soloCodigo
          ? 'Código guardado en ${actualizado.nombre}'
          : '${actualizado.nombre} actualizado.',
    );
  }

  /// Quita un producto de la lista local y de la cuenta abierta.
  void _quitarProductoLocal(String id) {
    if (!mounted) return;
    setState(() {
      _productos.removeWhere((item) => item.id == id);
    });
    unawaited(_cacheEliminar(id));
    final enCuenta = _cuenta.itemDe(id);
    if (enCuenta != null) {
      _cuenta.quitar(enCuenta);
    }
  }

  /// Pide confirmación y elimina el producto en backend y lista local.
  Future<void> _eliminarProducto(Producto producto) async {
    final confirmado = await ConfirmDeleteDialog.show(
      context,
      title: '¿Eliminar ${producto.nombre}?',
      message:
          'El producto se borrará del inventario. Esta acción no se puede deshacer.',
    );
    if (!mounted || !confirmado) {
      return;
    }
    try {
      final mensaje = await _api.eliminarProducto(producto.id);
      if (!mounted) return;
      _quitarProductoLocal(producto.id);
      _snack(mensaje);
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
      } else {
        _snack(error.message);
      }
    } catch (_) {
      if (mounted) {
        _snack('No se pudo eliminar el producto. Intenta de nuevo.');
      }
    }
  }

  /// Elimina una categoría personalizada desde el selector de filtros.
  Future<void> _eliminarCategoria(CategoryOption option) async {
    final item = CategoryService.instance.buscar(option.value);
    if (item == null || !item.esPersonalizada) return;
    final mensaje = await DeleteCategoryDialog.show(
      context,
      api: _api,
      categoria: item,
    );
    if (!mounted || mensaje == null) return;
    setState(() {
      if ((_categoriaFiltro ?? '').toLowerCase() == item.nombre.toLowerCase()) {
        _categoriaFiltro = null;
      }
    });
    _snack(mensaje);
    await _cargar(q: _searchController.text);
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
    if (_checkoutAbierto) return;
    if (mounted) setState(() => _checkoutAbierto = true);
    CheckoutResult? result;
    try {
      result = await CheckoutDialog.show(
        context,
        api: _api,
        theme: _theme,
        cuenta: _cuenta,
        modulo: 'retail',
        // Catálogo local para la pistola escáner (sin ir al servidor).
        catalogo: _productos,
      );
    } finally {
      if (mounted) setState(() => _checkoutAbierto = false);
    }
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

    // Una venta o alta cambia el inventario: se refresca la caché del catálogo.
    if (factura != null || (result?.inventarioCambiado ?? false)) {
      await _cargar(q: _searchController.text, forzarRed: true);
    }
  }

  /// Pausa la micro-animación mientras se desplazan listas largas.
  ///
  /// El cambio se difiere al siguiente frame porque las listas `shrinkWrap`
  /// despachan notificaciones durante el layout (p. ej. el menú de categorías).
  bool _manejarScroll(ScrollNotification notificacion) {
    final enMovimiento = notificacion is! ScrollEndNotification;
    if (enMovimiento == _scrollEnCurso || !mounted) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scrollEnCurso == enMovimiento) return;
      setState(() => _scrollEnCurso = enMovimiento);
    });
    return false;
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
      final cache = _catalogoCacheado
          ? await ProductosCache.leer(
              storeId: _cacheStoreId,
              businessMode: _cacheBusinessMode,
              modulo: _cacheModulo,
            )
          : null;
      final productos =
          cache ??
          await _api.getProductos(
            limit: ProductosCache.maximoProductos,
            modulo: _cacheModulo,
          );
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
          content: Text(AppSettings.traducirLibre(message)),
          action: actionLabel != null && onAction != null
              ? SnackBarAction(
                  label: AppSettings.traducirLibre(actionLabel),
                  onPressed: onAction,
                )
              : null,
        ),
      );
  }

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
      child: NotificationListener<ScrollNotification>(
        onNotification: _manejarScroll,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: ResponsiveRailScaffold(
            selectedIndex: 0,
            destinations: const <NavigationRailDestination>[
              NavigationRailDestination(
                icon: Icon(Icons.point_of_sale_outlined),
                selectedIcon: Icon(Icons.point_of_sale_rounded),
                label: Text('Ventas'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.shopping_cart_outlined),
                selectedIcon: Icon(Icons.shopping_cart_rounded),
                label: Text('Cuenta'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.menu_book_outlined),
                label: Text('Fiado'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.bar_chart_rounded),
                label: Text('Reportes'),
              ),
              NavigationRailDestination(
                icon: Icon(Icons.local_shipping_outlined),
                label: Text('Proveedores'),
              ),
            ],
            onDestinationSelected: _onRailSelect,
            trailing: _buildAjustesMenu(),
            child: LandscapeBackground(
              safeArea: true,
              assetPath: _theme.assetPath,
              scrimOverlay: _theme.scrimOverlay,
              fallbackGradient: _theme.fallbackGradient,
              child: Column(
                children: [
                  ModeBanners(
                    onVolver: _volverANegocioReal,
                    api: _api,
                    conPadding: true,
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final ancho = constraints.maxWidth;
                        final tabletODesktop = !Responsive.esMovil(ancho);
                        final desktop = Responsive.esDesktop(ancho);
                        final short = constraints.maxHeight < 560;
                        final horizontalPadding = tabletODesktop ? 20.0 : 14.0;

                        // ---- Tablet (600–1024) / Laptop (>1024): POS 2 columnas ----
                        // Izquierda: buscador + catálogo adaptativo; derecha:
                        // ticket fijo con el botón de cobro siempre visible.
                        if (tabletODesktop) {
                          return Padding(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPadding,
                              14,
                              horizontalPadding,
                              18,
                            ),
                            child: Column(
                              children: [
                                _buildTopBar(),
                                const SizedBox(height: 12),
                                Expanded(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            _buildAccionesCompactas(),
                                            const SizedBox(height: 10),
                                            Expanded(
                                              child: _buildProductsPanel(
                                                dense: short,
                                                tablet: true,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      SizedBox(
                                        width: desktop ? 360 : 310,
                                        child: _buildTicketFijo(),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        // ---------------- Móvil (<600): scroll unificado intacto ----
                        // CustomScrollView + SliverGrid: virtualiza los 500
                        // productos (solo se construyen los visibles).
                        return CustomScrollView(
                          key: const PageStorageKey<String>(
                            'inventory_scroll_view',
                          ),
                          controller: _inventoryScroll,
                          physics: const AlwaysScrollableScrollPhysics(),
                          scrollCacheExtent: const ScrollCacheExtent.pixels(400),
                          slivers: [
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalPadding,
                                14,
                                horizontalPadding,
                                0,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: _buildTopBar(),
                              ),
                            ),
                            const SliverToBoxAdapter(child: SizedBox(height: 12)),
                            SliverPadding(
                              padding: EdgeInsets.symmetric(
                                horizontal: horizontalPadding,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: _buildActionPanel(
                                  horizontal: true,
                                  dense: short,
                                ),
                              ),
                            ),
                            const SliverToBoxAdapter(child: SizedBox(height: 12)),
                            ..._buildProductsSlivers(
                              horizontalPadding: horizontalPadding,
                              dense: short,
                            ),
                            const SliverToBoxAdapter(child: SizedBox(height: 32)),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _onRailSelect(int indice) {
    switch (indice) {
      case 1:
        unawaited(_abrirCobrar());
      case 2:
        unawaited(_abrirDeudores());
      case 3:
        unawaited(_abrirReportes());
      case 4:
        if (ApiConfig.proveedoresDisponibles) {
          unawaited(Navigator.of(context).push(ProveedoresScreen.route()));
        }
    }
  }

  /// Barra compacta de acciones para tablet/laptop (sin estirar la pantalla).
  Widget _buildAccionesCompactas() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      borderRadius: 16,
      blur: 0,
      showShadow: false,
      child: Row(
        children: [
          Expanded(
            child: GlassButton(
              label: _etiquetaFiado(),
              icon: Icons.menu_book_rounded,
              fontSize: 12.5,
              padding: const EdgeInsets.symmetric(vertical: 10),
              onPressed: _abrirDeudores,
            ),
          ),
          const SizedBox(width: 8),
          GlassButton(
            label: 'Nuevo producto',
            icon: Icons.add_rounded,
            expanded: false,
            fontSize: 12.5,
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: _abrirAgregar,
          ),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Más acciones',
            color: const Color(0xF21C3D42),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppTheme.glassBorder),
            ),
            onSelected: (valor) async {
              switch (valor) {
                case 'alta':
                  await _abrirAltaRapida();
                case 'quitar':
                  await _abrirQuitar();
                case 'nota':
                  await _abrirEscanerNota();
                case 'malife':
                  await _importarNotaMalife();
                case 'pdf':
                  await _importarNotaPdf();
                case 'proveedor':
                  await _abrirCreadorNota();
                case 'cortes':
                  await _abrirReportes();
                case 'empleados':
                  await _abrirEmpleados();
                case 'respaldo':
                  await _abrirRespaldo();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'alta',
                child: Text('Alta rápida con escáner'),
              ),
              PopupMenuItem(value: 'quitar', child: Text('Quitar producto')),
              PopupMenuItem(
                value: 'nota',
                child: Text('Escanear nota de proveedor'),
              ),
              PopupMenuItem(
                value: 'malife',
                child: Text('Importar Nota de MaLife'),
              ),
              PopupMenuItem(value: 'pdf', child: Text('Importar PDF')),
              PopupMenuItem(
                value: 'proveedor',
                child: Text('Generar Nota de Proveedor'),
              ),
              PopupMenuItem(value: 'cortes', child: Text('Ganancias y cortes')),
              PopupMenuItem(value: 'empleados', child: Text('Empleados')),
              PopupMenuItem(value: 'respaldo', child: Text('Respaldo')),
            ],
            child: GlassIcon(
              icon: Icons.more_horiz_rounded,
              size: 38,
              iconSize: 20,
              color: AppTheme.sand,
            ),
          ),
        ],
      ),
    );
  }

  /// Ticket/carrito fijo a la derecha en tablet/laptop con cobro siempre visible.
  Widget _buildTicketFijo() {
    return ValueListenableBuilder<int>(
      valueListenable: _cuenta.revision,
      builder: (context, _, _) {
        final vacia = _cuenta.vacia;
        return GlassContainer(
          padding: const EdgeInsets.all(12),
          borderRadius: 20,
          blur: 0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  GlassIcon(
                    icon: Icons.receipt_long_outlined,
                    size: 36,
                    iconSize: 18,
                    color: AppTheme.countryAccent,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Cuenta de cobro',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  GlassChip(
                    label: '${_cuenta.unidades} u.',
                    color: vacia ? AppTheme.mint : AppTheme.countryAccent,
                    fontSize: 11,
                  ),
                ],
              ),
              const Divider(height: 14, color: AppTheme.glassBorder),
              Expanded(
                child: vacia
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'Agrega productos del catálogo o escanea '
                            'un código para empezar la venta.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.mint,
                            ),
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: EdgeInsets.zero,
                        addAutomaticKeepAlives: false,
                        scrollCacheExtent: ScrollCacheExtent.pixels(200),
                        itemCount: _cuenta.items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final item = _cuenta.items[index];
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x66101E21),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppTheme.glassBorder),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        item.producto.nombre,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.ivory,
                                        ),
                                      ),
                                      Text(
                                        '${item.cantidad} × ${formatMoney(item.producto.precioVenta)}',
                                        style: TextStyle(
                                          fontSize: 10,
                                          color: AppTheme.mint.withValues(
                                            alpha: 0.85,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  formatMoney(item.subtotal),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.sand,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                GlassIconButton(
                                  icon: Icons.remove_rounded,
                                  size: 28,
                                  iconSize: 15,
                                  color: AppTheme.terracottaLight,
                                  tooltip: 'Quitar 1 unidad',
                                  onPressed: () =>
                                      setState(() => _cuenta.restar(item)),
                                ),
                                const SizedBox(width: 4),
                                GlassIconButton(
                                  icon: Icons.add_rounded,
                                  size: 28,
                                  iconSize: 15,
                                  color: AppTheme.emeraldGlow,
                                  tooltip: 'Agregar 1 unidad',
                                  onPressed: item.isFreeItem
                                      ? null
                                      : () =>
                                            setState(() => _cuenta.sumar(item)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
              const Divider(height: 14, color: AppTheme.glassBorder),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Total',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.mint,
                      ),
                    ),
                  ),
                  Text(
                    formatMoney(_cuenta.total),
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.ivory,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              GlassButton(
                label: vacia
                    ? 'COBRAR'
                    : 'COBRAR ${formatMoney(_cuenta.total)}',
                icon: Icons.payments_rounded,
                primary: true,
                primaryColor: AppTheme.countryAccent,
                fontSize: 15,
                padding: const EdgeInsets.symmetric(vertical: 14),
                onPressed: _abrirCobrar,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopBar() {
    final acentoPais = AppTheme.countryAccent;
    return GlassContainer(
      padding: EdgeInsets.zero,
      borderRadius: 20,
      blur: 0,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(20)),
              child: CountryAmbientAnimation(
                activa: !_checkoutAbierto && !_scrollEnCurso,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const GlassContainer(
                        padding: EdgeInsets.all(10),
                        borderRadius: 16,
                        child: MarcaIcono(size: 26),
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
                                      color: acentoPais.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: acentoPais.withValues(
                                          alpha: 0.40,
                                        ),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.badge_outlined,
                                          size: 10,
                                          color: acentoPais,
                                        ),
                                        const SizedBox(width: 3),
                                        Flexible(
                                          child: Text(
                                            ApiConfig.isOwner
                                                ? 'Dueño'
                                                : 'Cajero: ${ApiConfig.employeeName}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: acentoPais,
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
                  ),
                ),
                const SizedBox(width: 10),
                Tooltip(
                  message: 'Abrir cuenta de cobro',
                  child: _buildCuentaChip(),
                ),
                if (ApiConfig.proveedoresDisponibles) ...[
                  const SizedBox(width: 8),
                  GlassIconButton(
                    key: const ValueKey('proveedores-directo'),
                    icon: Icons.local_shipping_outlined,
                    tooltip: 'Proveedores',
                    onPressed: () =>
                        Navigator.of(context).push(ProveedoresScreen.route()),
                  ),
                ],
                const SizedBox(width: 8),
                _buildAjustesMenu(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Menú único de ajustes: cortes, empleados, respaldo, guía y salir.
  Widget _buildAjustesMenu() {
    PopupMenuItem<String> item(String valor, IconData icono, String texto) {
      return PopupMenuItem<String>(
        value: valor,
        height: 46,
        child: Row(
          children: [
            Icon(icono, size: 19, color: AppTheme.sand),
            const SizedBox(width: 10),
            Expanded(
              child: Text(texto, style: const TextStyle(fontSize: 14.5)),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: 'Ajustes',
      color: const Color(0xF21C3D42),
      elevation: 8,
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.glassBorder),
      ),
      onSelected: (valor) async {
        switch (valor) {
          case 'cortes':
            await _abrirReportes();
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
            await _abrirCreadorNota();
          case 'modo':
            final modo = await cambiarModoNegocio(context, _api);
            if (!mounted) {
              return;
            }
            if (modo == 'food') {
              Navigator.of(context).pushReplacement(FoodScreen.route());
            } else if (modo == 'livestock') {
              Navigator.of(context).pushReplacement(RanchoScreen.route());
            } else if (modo == 'hardware') {
              Navigator.of(context).pushReplacement(HardwareScreen.route());
            }
          case 'idioma':
            await IdiomaRegionDialog.show(
              context,
              api: ApiConfig.isOwner ? _api : null,
            );
          case 'guia':
            await _abrirGuiaRapida();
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
        if (ApiConfig.isOwner) ...[
          item(
            'cortes',
            Icons.bar_chart_rounded,
            AppSettings.t('ganancias_cortes'),
          ),
          if (ApiConfig.empleadosDisponibles)
            item('empleados', Icons.badge_outlined, AppSettings.t('empleados')),
          item('plan', Icons.workspace_premium_outlined, 'Plan y Suscripción'),
          item('margen', Icons.percent_rounded, 'Margen de precios'),
          item(
            'respaldo',
            Icons.backup_outlined,
            AppSettings.t('respaldo_datos'),
          ),
        ],
        if (ApiConfig.proveedoresDisponibles)
          item('proveedores', Icons.local_shipping_outlined, 'Proveedores'),
        item(
          'nota_proveedor',
          Icons.note_add_outlined,
          'Generar Nota de Proveedor',
        ),
        item('idioma', Icons.language_rounded, AppSettings.t('idioma_region')),
        item('guia', Icons.help_outline_rounded, AppSettings.t('ver_guia')),
        item('salir', Icons.logout_rounded, AppSettings.t('cerrar_sesion')),
        appVersionMenuItem(),
      ],
      child: GlassIcon(
        icon: Icons.settings_outlined,
        size: 46,
        iconSize: 23,
        color: AppTheme.sand,
      ),
    );
  }

  /// Repite la guía de 3 tarjetas cuando se pida desde Ajustes.
  Future<void> _abrirGuiaRapida() async {
    await OnboardingDialog.show(context);
  }

  Widget _buildCuentaChip({bool compact = false}) {
    return ValueListenableBuilder<int>(
      valueListenable: _cuenta.revision,
      builder: (context, _, _) => _buildCuentaChipBody(compact: compact),
    );
  }

  Widget _buildCuentaChipBody({bool compact = false}) {
    final vacia = _cuenta.vacia;
    final color = vacia ? AppTheme.mint : AppTheme.countryAccent;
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

  /// Etiqueta del módulo de fiado adaptada al país (y al idioma cuando aplica).
  String _etiquetaFiado() {
    final base = AppSettings.t('fiado_libreta');
    if (AppSettings.language != 'es') return base;
    final etiqueta = AppSettings.countryConfig.labels.credit.toUpperCase();
    return '$etiqueta / LIBRETA';
  }

  Widget _buildActionPanel({bool horizontal = false, bool dense = false}) {
    // Regla de 3 toques: sólo las 3 acciones del día a día.
    return GlassContainer(
      padding: EdgeInsets.all(dense ? 10 : 14),
      borderRadius: 20,
      blur: 0,
      child: Column(
        mainAxisSize: horizontal ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BotonGigante(
            icon: Icons.payments_rounded,
            label: AppSettings.t('cobrar'),
            detalle: _cuenta.vacia
                ? 'Cobra y suma productos'
                : '${_cuenta.renglones} art. · ${formatMoney(_cuenta.total)}',
            primary: true,
            onTap: _abrirCobrar,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _BotonGigante(
                  icon: Icons.menu_book_rounded,
                  label: _etiquetaFiado(),
                  detalle: 'Deudores · envases',
                  onTap: _abrirDeudores,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _BotonGigante(
                  icon: Icons.inventory_2_rounded,
                  label: AppSettings.t('productos'),
                  detalle: 'Buscar · alta · stock',
                  onTap: _abrirProductosMenu,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          GlassButton(
            label: 'Escanear nota de proveedor',
            icon: Icons.document_scanner_outlined,
            fontSize: 12.5,
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: _abrirEscanerNota,
          ),
          const SizedBox(height: 6),
          GlassButton(
            label: 'Importar Nota de MaLife',
            icon: Icons.upload_file_outlined,
            fontSize: 12.5,
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: _importarNotaMalife,
          ),
          const SizedBox(height: 3),
          const Text(
            'Acepta notas .json generadas desde MaLife',
            key: ValueKey('importar-nota-guia'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: AppTheme.mint),
          ),
          const SizedBox(height: 6),
          GlassButton(
            label: 'Importar PDF',
            icon: Icons.description_outlined,
            fontSize: 12.5,
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: _importarNotaPdf,
          ),
          const SizedBox(height: 6),
          GlassButton(
            label: 'Generar Nota de Proveedor (gratis)',
            icon: Icons.note_add_outlined,
            fontSize: 12.5,
            padding: const EdgeInsets.symmetric(vertical: 10),
            onPressed: _abrirCreadorNota,
          ),
          if (!horizontal && !dense) ...[
            const Spacer(),
            const SizedBox(height: 14),
            GlassContainer(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              borderRadius: 14,
              blur: 0,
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
                        const Text(
                          'en todo tu negocio',
                          style: TextStyle(fontSize: 11, color: AppTheme.mint),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Menú simple de "Productos": buscar, agregar, alta rápida o quitar.
  Future<void> _abrirProductosMenu() async {
    final opcion = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => GlassThemeScope(
        theme: _theme,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: GlassContainer(
            padding: const EdgeInsets.all(16),
            borderRadius: 22,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  AppSettings.t('productos_titulo'),
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
                const SizedBox(height: 12),
                _OpcionProducto(
                  icon: Icons.search_rounded,
                  label: AppSettings.t('buscar_en_productos'),
                  onTap: () => Navigator.of(context).pop('buscar'),
                ),
                _OpcionProducto(
                  icon: Icons.add_rounded,
                  label: AppSettings.t('agregar_producto'),
                  onTap: () => Navigator.of(context).pop('agregar'),
                ),
                _OpcionProducto(
                  icon: Icons.bolt_rounded,
                  label: AppSettings.t('alta_rapida_escaner'),
                  onTap: () => Navigator.of(context).pop('alta'),
                ),
                if (ApiConfig.isOwner)
                  _OpcionProducto(
                    icon: Icons.remove_rounded,
                    label: AppSettings.t('quitar_ajustar'),
                    onTap: () => Navigator.of(context).pop('quitar'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    switch (opcion) {
      case 'buscar':
        _searchFocus.requestFocus();
      case 'agregar':
        await _abrirAgregar();
      case 'alta':
        await _abrirAltaRapida();
      case 'quitar':
        await _abrirQuitar();
    }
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
                Icon(Icons.cloud_off_rounded, size: 16, color: AppTheme.sand),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    AppSettings.t(
                      'sin_internet_guardado',
                    ).replaceAll('{n}', '$pendientes'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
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
                        : () async {
                            final restantes = await OfflineQueue.instance.sync(
                              _api,
                            );
                            if (!context.mounted) {
                              return;
                            }
                            if (restantes == 0) {
                              _snack(AppSettings.t('todo_guardado_nube'));
                            } else {
                              _snack(
                                'Aún no hay internet. '
                                'Lo intentamos de nuevo en un momento.',
                              );
                            }
                          },
                    child: Text(
                      sincronizando ? '...' : AppSettings.t('subir_ahora'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildProductsHeader({required bool dense}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
          if (!dense) ...[
            Row(
              children: [
                GlassIcon(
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
                      Text(
                        AppSettings.t('productos_titulo'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                      Text(
                        '$_totalUnidades ${AppSettings.t('unidades_existencia')}',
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
          ValueListenableBuilder<List<CategoriaItem>>(
            valueListenable: CategoryService.instance.detalles,
            builder: (context, detalles, _) {
              final nombres = detalles.map((item) => item.nombre).toList();
              return CategoryDropdown(
                value: _soloPendientes
                    ? '__pendientes__'
                    : _soloSinCodigo
                    ? '__sin_codigo__'
                    : (_categoriaFiltro ?? '__todas__'),
                hint: AppSettings.t('todas_categorias'),
                icon: Icons.filter_list_rounded,
                onCreate: () => CreateCategoryDialog.show(
                  context,
                  api: _api,
                  theme: _theme,
                ),
                onDelete: _eliminarCategoria,
                options: [
                  CategoryOption(
                    value: '__todas__',
                    label: AppSettings.t('todas_categorias'),
                  ),
                  CategoryOption(
                    value: '__pendientes__',
                    label: AppSettings.t('pendientes_precio'),
                    badge: _pendientesCount > 0,
                  ),
                  const CategoryOption(
                    value: '__sin_codigo__',
                    label: 'Sin código de barras',
                  ),
                  for (final item in detalles)
                    CategoryOption(
                      value: item.nombre,
                      label: item.nombre,
                      deletable: item.esPersonalizada,
                    ),
                  // El valor activo siempre existe en los items (evita resets).
                  if (_categoriaFiltro != null &&
                      !nombres.any(
                        (nombre) =>
                            nombre.toLowerCase() ==
                            _categoriaFiltro!.toLowerCase(),
                      ))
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
                      _soloSinCodigo = false;
                    } else if (v == '__pendientes__') {
                      _categoriaFiltro = null;
                      _soloPendientes = true;
                      _soloSinCodigo = false;
                    } else if (v == '__sin_codigo__') {
                      _categoriaFiltro = null;
                      _soloPendientes = false;
                      _soloSinCodigo = true;
                    } else {
                      _categoriaFiltro = v;
                      _soloPendientes = false;
                      _soloSinCodigo = false;
                    }
                  });
                  _cargar(q: _searchController.text);
                },
              );
            },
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
                      focusNode: _searchFocus,
                      hint: compact
                          ? AppSettings.t('buscar_producto')
                          : AppSettings.t('buscar_producto_largo'),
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
        ],
    );
  }

  List<Widget> _buildProductsSlivers({
    required double horizontalPadding,
    required bool dense,
  }) {
    final header = GlassContainer(
      padding: EdgeInsets.all(dense ? 12 : 16),
      borderRadius: 20,
      child: _buildProductsHeader(dense: dense),
    );
    return [
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        sliver: SliverToBoxAdapter(child: header),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 10)),
      ..._buildProductosGridSlivers(horizontalPadding: horizontalPadding),
    ];
  }

  Widget _buildProductsPanel({
    bool dense = false,
    bool scrollWithPage = false,
    bool tablet = false,
  }) {
    return GlassContainer(
      padding: EdgeInsets.all(dense ? 12 : 16),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildProductsHeader(dense: dense),
          if (scrollWithPage)
            _buildProductos(scrollWithPage: true)
          else
            Expanded(
              child: _buildProductos(
                columnasForzadas: tablet
                    ? Responsive.columnasCatalogo(
                        MediaQuery.sizeOf(context).width,
                      )
                    : null,
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildProductosGridSlivers({
    required double horizontalPadding,
  }) {
    if (_cargando && _productos.isEmpty) {
      return [
        const SliverToBoxAdapter(
          child: SizedBox(
            height: 240,
            child: GlassLoading(message: 'Cargando inventario...'),
          ),
        ),
      ];
    }

    if (_error != null && _productos.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 300,
            child: GlassEmptyState(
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
            ),
          ),
        ),
      ];
    }

    if (_productos.isEmpty) {
      final buscando = _searchController.text.trim().isNotEmpty;
      return [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 300,
            child: GlassEmptyState(
              icon: buscando
                  ? Icons.search_off_rounded
                  : Icons.inventory_2_outlined,
              title: buscando ? 'Sin resultados' : 'Sin productos',
              message: buscando
                  ? 'No hay productos que coincidan con "${_searchController.text.trim()}".'
                  : 'Aún no hay productos. Agrega el primero para empezar a vender.',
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
            ),
          ),
        ),
      ];
    }

    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 340,
            mainAxisExtent: 304,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, index) {
              final producto = _productos[index];
              return RepaintBoundary(
                child: ProductCard(
                  key: ValueKey(producto.id),
                  producto: producto,
                  ajustando: false,
                  onMenos: producto.sinStock
                      ? null
                      : () => _ajustar(producto, -1),
                  onMas: () => _ajustar(producto, 1),
                  onEditar: () => _editar(producto),
                  onAgregar: () => _agregarACuenta(producto),
                  onAsignarCodigo: () => _asignarCodigo(producto),
                  onEliminar: () => _eliminarProducto(producto),
                  categorias: CategoryService.instance.categorias.value,
                  onCambiarCategoria: (nueva) =>
                      _cambiarCategoria(producto, nueva),
                  onCrearCategoria: () => _crearCategoriaPara(producto),
                ),
              );
            },
            childCount: _productos.length,
            addAutomaticKeepAlives: false,
          ),
        ),
      ),
    ];

    if (_hayMas) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              12,
              horizontalPadding,
              4,
            ),
            child: GlassButton(
              label: AppSettings.t('cargar_mas'),
              icon: Icons.expand_more_rounded,
              onPressed: _buscando ? null : _cargarMas,
            ),
          ),
        ),
      );
    }
    return slivers;
  }

  Widget _buildProductos({bool scrollWithPage = false, int? columnasForzadas}) {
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
        title: buscando ? 'Sin resultados' : 'Sin productos',
        message: buscando
            ? 'No hay productos que coincidan con '
                  '"${_searchController.text.trim()}".'
            : 'Aún no hay productos. Agrega el primero para empezar a vender.',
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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final ancho = constraints.maxWidth;
          final columnas = columnasForzadas;
          final delegate = columnas == null
              ? const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 340,
                  mainAxisExtent: 304,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                )
              : SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columnas,
                  mainAxisExtent: (ancho - 12 * (columnas - 1)) / columnas < 300
                      ? 352
                      : 304,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                );
          return GridView.builder(
            shrinkWrap: scrollWithPage,
            addAutomaticKeepAlives: false,
            scrollCacheExtent: ScrollCacheExtent.pixels(250),
            physics: scrollWithPage
                ? const NeverScrollableScrollPhysics()
                : const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(top: 2, bottom: 4, right: 2),
            gridDelegate: delegate,
            itemCount: _productos.length,
            itemBuilder: (context, index) {
              final producto = _productos[index];
              // Ajuste optimista: sin spinner que bloquee nuevos toques.
              return ProductCard(
                key: ValueKey(producto.id),
                producto: producto,
                ajustando: false,
                onMenos: producto.sinStock
                    ? null
                    : () => _ajustar(producto, -1),
                onMas: () => _ajustar(producto, 1),
                onEditar: () => _editar(producto),
                onAgregar: () => _agregarACuenta(producto),
                onAsignarCodigo: () => _asignarCodigo(producto),
                onEliminar: () => _eliminarProducto(producto),
                categorias: CategoryService.instance.categorias.value,
                onCambiarCategoria: (nueva) =>
                    _cambiarCategoria(producto, nueva),
                onCrearCategoria: () => _crearCategoriaPara(producto),
              );
            },
          );
        },
      ),
    );

    final botonMas = !_hayMas
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: GlassButton(
              label: AppSettings.t('cargar_mas'),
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

/// Botón grande y evidente para las acciones principales.
class _BotonGigante extends StatelessWidget {
  const _BotonGigante({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detalle,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final String? detalle;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final color = primary ? AppTheme.velvetBlack : AppTheme.ivory;
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderRadius: 16,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: primary
            ? [AppTheme.countryAccent, AppTheme.countryAccent]
            : const [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: ConstrainedBox(
        // Zona táctil mínima de 64 px en la acción principal.
        constraints: BoxConstraints(minHeight: primary ? 52 : 44),
        child: Row(
          children: [
            Icon(icon, size: primary ? 30 : 24, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: primary ? 19 : 14.5,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                      color: color,
                    ),
                  ),
                  if (detalle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      detalle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: primary ? 12.5 : 10.5,
                        fontWeight: FontWeight.w600,
                        color: primary
                            ? AppTheme.velvetBlack.withValues(alpha: 0.7)
                            : AppTheme.mint,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opción grande del menú de Productos.
class _OpcionProducto extends StatelessWidget {
  const _OpcionProducto({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassContainer(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        borderRadius: 14,
        blur: 0,
        showShadow: false,
        borderColor: AppTheme.glassBorder,
        gradient: const LinearGradient(
          colors: [Color(0xCC334B51), Color(0xB31F3B40)],
        ),
        child: Row(
          children: [
            Icon(icon, size: 24, color: AppTheme.sand),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.ivory,
                ),
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppTheme.mint),
          ],
        ),
      ),
    );
  }
}
