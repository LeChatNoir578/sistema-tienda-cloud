import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/assign_barcode_dialog.dart';
import '../dialogs/backup_dialog.dart';
import '../dialogs/confirm_delete_dialog.dart';
import '../dialogs/checkout_dialog.dart';
import '../dialogs/onboarding_dialog.dart';
import '../dialogs/pricing_settings_dialog.dart';
import '../dialogs/subscription_modal.dart';
import '../models/anaquel.dart';
import '../models/cotizacion.dart';
import '../models/cuenta.dart';
import '../models/producto.dart';
import '../services/anaqueles_cache.dart';
import '../services/api_service.dart';
import '../services/productos_cache.dart';
import '../services/assistant_bridge.dart';
import '../theme/app_theme.dart';
import '../utils/cambiar_modo.dart';
import '../utils/formatters.dart';
import '../utils/file_picker.dart';
import '../utils/importar_nota_malife.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/mode_banners.dart';
import '../widgets/responsive_layout.dart';
import '../widgets/version_badge.dart';
import 'dashboard_screen.dart';
import 'empleados_screen.dart';
import 'food_screen.dart';
import 'invoice_scanner_screen.dart';
import 'rancho_screen.dart';
import 'proveedores_screen.dart';
import 'supplier_note_creator_screen.dart';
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
  bool _anaquelesDelServidor = false;
  String? _anaquelFiltro; // null = todos · '' = sin anaquel · id = anaquel
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _productos =
        ProductosCache.memoria(
          storeId: _cacheStoreId,
          businessMode: 'hardware',
          modulo: 'hardware',
        )?.toList() ??
        <Producto>[];
    if (_productos.isNotEmpty) _cargando = false;
    unawaited(_api.refrescarSuscripcionEnSilencio());
    _cargarAnaquelesCache();
    _cargar();

    AssistantBridge.instance.registrar(
      this,
      AssistantContexto(
        cuenta: _cuenta,
        catalogo: () => _productos,
        api: _api,
        refrescar: () {
          if (mounted) unawaited(_cargar());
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

  String get _cacheStoreId => ApiConfig.storeId ?? 'anon';

  Future<void> _cargarAnaquelesCache() async {
    final lista = await AnaquelesCache.leer(
      storeId: _cacheStoreId,
      businessMode: 'hardware',
    );
    // Nunca pisa una respuesta más reciente del servidor.
    if (!mounted ||
        _anaquelesDelServidor ||
        _anaqueles.isNotEmpty ||
        lista == null ||
        lista.isEmpty) {
      return;
    }
    setState(() => _anaqueles = lista);
  }

  Future<void> _guardarAnaquelesCache(List<Anaquel> lista) async {
    await AnaquelesCache.guardar(
      storeId: _cacheStoreId,
      businessMode: 'hardware',
      anaqueles: lista,
    );
  }

  /// Recarga sólo los anaqueles (con conteo) tras asignar o borrar.
  Future<void> _refrescarAnaqueles() async {
    try {
      final lista = await _api.getAnaqueles();
      await _guardarAnaquelesCache(lista);
      if (!mounted) return;
      setState(() {
        _anaqueles = lista;
        _anaquelesDelServidor = true;
        final filtro = _anaquelFiltro;
        if (filtro != null &&
            filtro.isNotEmpty &&
            !_anaqueles.any((a) => a.id == filtro)) {
          _anaquelFiltro = null;
        }
      });
    } catch (_) {
      // Se conserva la lista local/caché si falla la red.
    }
  }

  Future<void> _guardarCacheProductos(List<Producto> productos) =>
      ProductosCache.guardar(
        storeId: _cacheStoreId,
        businessMode: 'hardware',
        modulo: 'hardware',
        productos: productos,
      );

  Future<void> _cargar({bool forzarRed = false}) async {
    if (!forzarRed) {
      final cache = await ProductosCache.leer(
        storeId: _cacheStoreId,
        businessMode: 'hardware',
        modulo: 'hardware',
      );
      if (!mounted) return;
      if (cache != null && cache.isNotEmpty) {
        // Catálogo al instante: sólo se vuelve a consultar al editar/agregar.
        if (_productos.isEmpty) {
          setState(() {
            _productos = cache;
            _cargando = false;
            _error = null;
          });
        }
        return;
      }
    }
    if (mounted) {
      setState(() {
        if (_productos.isEmpty && _cotizaciones.isEmpty) _cargando = true;
        _error = null;
      });
    }
    try {
      final productos = await _api.getProductos(
        limit: ProductosCache.maximoProductos,
        modulo: 'hardware',
      );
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
          _anaquelesDelServidor = true;
          final filtro = _anaquelFiltro;
          if (filtro != null &&
              filtro.isNotEmpty &&
              !_anaqueles.any((a) => a.id == filtro)) {
            _anaquelFiltro = null;
          }
        }
        _cargando = false;
      });
      unawaited(_guardarCacheProductos(productos));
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

  Anaquel? _anaquelPorId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final anaquel in _anaqueles) {
      if (anaquel.id == id) return anaquel;
    }
    return null;
  }

  String? _nombreAnaquel(String? id) => _anaquelPorId(id)?.nombre;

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

  Future<void> _abrirProducto({Producto? producto}) async {
    final resultado = await _ProductoHardwareDialog.show(
      context,
      api: _api,
      anaqueles: _anaqueles,
      producto: producto,
    );
    // Puede haberse creado un anaquel rápido dentro del formulario.
    await _refrescarAnaqueles();
    if (!mounted || resultado == null) return;
    if (resultado.eliminado) {
      _quitarProductoHardware(resultado.producto);
      _snack('${resultado.producto.nombre} eliminado.');
      return;
    }
    final guardado = resultado.producto;
    setState(() {
      final i = _productos.indexWhere((p) => p.id == guardado.id);
      if (i >= 0) {
        _productos[i] = guardado;
      } else {
        _productos.insert(0, guardado);
      }
    });
    unawaited(_guardarCacheProductos(_productos));
    _snack(
      producto == null
          ? '${guardado.nombre} agregado al inventario.'
          : (resultado.soloCodigo
                ? 'Código guardado en ${guardado.nombre}'
                : '${guardado.nombre} actualizado.'),
    );
  }

  /// Quita un producto de la lista local y de la cuenta abierta.
  void _quitarProductoHardware(Producto producto) {
    if (!mounted) return;
    setState(() {
      _productos.removeWhere((p) => p.id == producto.id);
    });
    unawaited(
      ProductosCache.eliminarProducto(
        storeId: _cacheStoreId,
        businessMode: 'hardware',
        modulo: 'hardware',
        productoId: producto.id,
      ),
    );
    final enCuenta = _cuenta.itemDe(producto.id);
    if (enCuenta != null) _cuenta.quitar(enCuenta);
  }

  /// Pide confirmación y elimina el producto en backend y lista local.
  Future<void> _eliminarProductoHardware(Producto producto) async {
    final confirmado = await ConfirmDeleteDialog.show(
      context,
      title: '¿Eliminar ${producto.nombre}?',
      message:
          'El producto se borrará del inventario. Esta acción no se puede deshacer.',
    );
    if (!mounted || !confirmado) return;
    try {
      final mensaje = await _api.eliminarProducto(producto.id);
      if (!mounted) return;
      _quitarProductoHardware(producto);
      _snack(mensaje);
    } on ApiException catch (error) {
      if (!mounted) return;
      _snack(error.message);
    } catch (_) {
      if (mounted) _snack('No se pudo eliminar el producto. Intenta de nuevo.');
    }
  }

  /// Escanea un código de barras y lo asigna a un producto ya registrado.
  Future<void> _asignarCodigoHardware(Producto producto) async {
    final codigo = await AssignBarcodeDialog.show(
      context,
      productoNombre: producto.nombre,
    );
    if (!mounted || codigo == null || codigo.trim().isEmpty) return;
    try {
      final actualizado = await _api.actualizarProductoCampos(producto.id, {
        'barcode': codigo.trim(),
      });
      if (!mounted) return;
      setState(() {
        final i = _productos.indexWhere((p) => p.id == actualizado.id);
        if (i >= 0) _productos[i] = actualizado;
      });
      unawaited(
        ProductosCache.actualizarProducto(
          storeId: _cacheStoreId,
          businessMode: 'hardware',
          modulo: 'hardware',
          producto: actualizado,
        ),
      );
      _snack('Código guardado en ${actualizado.nombre}');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 409) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Código ya registrado'),
            content: Text(error.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Entendido'),
              ),
            ],
          ),
        );
      } else {
        _snack(error.message);
      }
    } catch (_) {
      if (mounted) _snack('No se pudo guardar el código. Intenta de nuevo.');
    }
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
      unawaited(
        ProductosCache.actualizarProducto(
          storeId: _cacheStoreId,
          businessMode: 'hardware',
          modulo: 'hardware',
          producto: actualizado,
        ),
      );
      _snack(
        nuevo == null
            ? '${producto.nombre} quedó sin anaquel.'
            : '${producto.nombre} movido a ${_nombreAnaquel(nuevo) ?? 'anaquel'}.',
      );
      await _refrescarAnaqueles();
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
        String? shelfId = (nueva['shelf_id'] ?? '').toString().trim();
        if (shelfId.isNotEmpty && !_anaqueles.any((a) => a.id == shelfId)) {
          shelfId = null;
        }
        final shelfNombre = (nueva['shelf'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (shelfId == null && shelfNombre.isNotEmpty) {
          for (final anaquel in _anaqueles) {
            if (anaquel.nombre.toLowerCase() == shelfNombre ||
                (anaquel.codigo ?? '').toLowerCase() == shelfNombre) {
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

  /// Surtir +1 al instante en memoria y sincronizar con FastAPI en segundo plano.
  Future<void> _surtirOptimista(Producto producto) async {
    final i = _productos.indexWhere((p) => p.id == producto.id);
    if (i < 0) return;
    final optimista = producto.copyWith(cantidad: producto.cantidad + 1);
    setState(() => _productos[i] = optimista);
    unawaited(_guardarCacheProductos(_productos));
    try {
      final actualizado = await _api.ajustarStock(producto.id, 1);
      if (!mounted) return;
      final actual = _productos.indexWhere((p) => p.id == actualizado.id);
      if (actual >= 0) {
        setState(() => _productos[actual] = actualizado);
        unawaited(_guardarCacheProductos(_productos));
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      final actual = _productos.indexWhere((p) => p.id == producto.id);
      if (actual >= 0) {
        setState(() => _productos[actual] = producto);
        unawaited(_guardarCacheProductos(_productos));
      }
      _snack(error.message);
    } catch (_) {
      if (!mounted) return;
      final actual = _productos.indexWhere((p) => p.id == producto.id);
      if (actual >= 0) {
        setState(() => _productos[actual] = producto);
        unawaited(_guardarCacheProductos(_productos));
      }
      _snack('No se pudo surtir el producto.');
    }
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
    if ((resultado?.factura) != null ||
        (resultado?.inventarioCambiado ?? false)) {
      await _cargar(forzarRed: true);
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
          child: ResponsiveCenter(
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
                  await _abrirCreadorNota();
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
        GlassButton(
          label: '+ Nuevo producto',
          icon: Icons.add_rounded,
          filled: true,
          tint: AppTheme.acentoHardware,
          foreground: AppTheme.onAccentForMode('hardware'),
          fontSize: 14.5,
          padding: const EdgeInsets.symmetric(vertical: 12),
          onPressed: () => _abrirProducto(),
        ),
        const SizedBox(height: 8),
        const SizedBox(height: 6),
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
        const SizedBox(height: 8),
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
                        anaquel: _anaquelPorId(producto.shelfId),
                        onEditar: () => _abrirProducto(producto: producto),
                        onAsignarCodigo: () => _asignarCodigoHardware(producto),
                        onEliminar: () => _eliminarProductoHardware(producto),
                        onAsignarAnaquel: () => _asignarAnaquel(producto),
                        onSurtir: () => _surtirOptimista(producto),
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
        key: const ValueKey('anaquel-chip-todos'),
        label: 'Todos',
        selected: _anaquelFiltro == null,
        onTap: () => setState(() => _anaquelFiltro = null),
      ),
      for (final anaquel in _anaqueles)
        _AnaquelChip(
          key: ValueKey('anaquel-chip-${anaquel.id}'),
          label: anaquel.nombre,
          selected: _anaquelFiltro == anaquel.id,
          onTap: () => setState(() {
            _anaquelFiltro = _anaquelFiltro == anaquel.id ? null : anaquel.id;
          }),
        ),
      _AnaquelChip(
        key: const ValueKey('anaquel-chip-sin'),
        label: sinAnaquel > 0 ? 'Sin asignar ($sinAnaquel)' : 'Sin asignar',
        selected: _anaquelFiltro == '',
        onTap: () => setState(() {
          _anaquelFiltro = _anaquelFiltro == '' ? null : '';
        }),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 48,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < chips.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Center(child: chips[i]),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        GlassButton(
          label: 'Gestionar anaqueles',
          icon: Icons.storage_rounded,
          filled: true,
          tint: AppTheme.acentoHardware,
          foreground: AppTheme.onAccentForMode('hardware'),
          fontSize: 12.5,
          padding: const EdgeInsets.symmetric(vertical: 10),
          onPressed: _abrirGestorAnaqueles,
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
                  style: TextStyle(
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
    required this.onEditar,
    this.anaquel,
    this.onAsignarAnaquel,
    this.onAsignarCodigo,
    this.onEliminar,
  });

  final Producto producto;
  final VoidCallback onSurtir;
  final VoidCallback onAgregar;
  final VoidCallback onEditar;
  final Anaquel? anaquel;
  final VoidCallback? onAsignarAnaquel;
  final VoidCallback? onAsignarCodigo;
  final VoidCallback? onEliminar;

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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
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
                        if ((producto.medida ?? '').isNotEmpty)
                          producto.medida!,
                        if ((producto.ubicacion ?? '').isNotEmpty)
                          producto.ubicacion!,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.mint,
                      ),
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
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.sand,
                ),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.edit_outlined,
                size: 34,
                iconSize: 17,
                color: AppTheme.sand,
                tooltip: 'Editar producto',
                onPressed: onEditar,
              ),
              if (onAsignarAnaquel != null)
                GlassIconButton(
                  icon: Icons.storage_rounded,
                  size: 34,
                  iconSize: 17,
                  color: AppTheme.acentoHardware,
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
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (anaquel != null)
                      GlassChip(
                        label: _recorte(anaquel!.etiqueta),
                        icon: Icons.storage_rounded,
                        color: AppTheme.acentoHardware,
                        textColor: AppTheme.ivory,
                        fontSize: 9.5,
                      ),
                    if ((producto.barcode ?? '').trim().isEmpty)
                      const GlassChip(
                        label: 'Sin código',
                        icon: Icons.qr_code_scanner_rounded,
                        color: AppTheme.amber,
                        textColor: AppTheme.amber,
                        fontSize: 9.5,
                      )
                    else
                      GlassChip(
                        label: _recorte(producto.barcode!.trim(), 22),
                        icon: Icons.qr_code_2_rounded,
                        color: AppTheme.mint,
                        fontSize: 9.5,
                      ),
                  ],
                ),
              ),
              if (onAsignarCodigo != null) ...[
                const SizedBox(width: 6),
                GlassIconButton(
                  icon: Icons.qr_code_scanner_rounded,
                  size: 32,
                  iconSize: 16,
                  color: (producto.barcode ?? '').trim().isEmpty
                      ? AppTheme.amber
                      : AppTheme.mint,
                  tooltip: (producto.barcode ?? '').trim().isEmpty
                      ? 'Asignar código de barras'
                      : 'Cambiar código de barras',
                  onPressed: onAsignarCodigo,
                ),
              ],
              if (onEliminar != null) ...[
                const SizedBox(width: 4),
                GlassIconButton(
                  icon: Icons.delete_outline_rounded,
                  size: 32,
                  iconSize: 16,
                  color: AppTheme.danger,
                  tooltip: 'Eliminar producto',
                  onPressed: onEliminar,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Texto corto para que el badge quepa en pantallas de 390 px.
  String _recorte(String texto, [int max = 18]) {
    return texto.length <= max ? texto : '${texto.substring(0, max - 1)}…';
  }
}

class _AnaquelChip extends StatelessWidget {
  const _AnaquelChip({
    super.key,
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
                ? AppTheme.acentoHardware
                : AppTheme.glassSurface.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppTheme.acentoHardware : AppTheme.glassBorder,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected
                  ? AppTheme.onAccentForMode('hardware')
                  : AppTheme.ivory,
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
                color: selected ? AppTheme.acentoHardware : AppTheme.mint,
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
              _opcion(context, 'Sin asignar', (actual ?? '').isEmpty, ''),
              for (final anaquel in anaqueles)
                _opcion(
                  context,
                  anaquel.etiqueta,
                  actual == anaquel.id,
                  anaquel.id,
                ),
              if (anaqueles.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'Aún no hay anaqueles. Créalos con "Gestionar anaqueles".',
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

/// Alta/edición de un anaquel: nombre obligatorio, código y descripción.
class _AnaquelFormDialog extends StatefulWidget {
  const _AnaquelFormDialog({this.anaquel});

  final Anaquel? anaquel;

  static Future<({String nombre, String codigo, String descripcion})?> show(
    BuildContext context, {
    Anaquel? anaquel,
  }) {
    return showDialog<({String nombre, String codigo, String descripcion})>(
      context: context,
      builder: (_) => _AnaquelFormDialog(anaquel: anaquel),
    );
  }

  @override
  State<_AnaquelFormDialog> createState() => _AnaquelFormDialogState();
}

class _AnaquelFormDialogState extends State<_AnaquelFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nombre;
  late final TextEditingController _codigo;
  late final TextEditingController _descripcion;

  @override
  void initState() {
    super.initState();
    _nombre = TextEditingController(text: widget.anaquel?.nombre ?? '');
    _codigo = TextEditingController(text: widget.anaquel?.codigo ?? '');
    _descripcion = TextEditingController(
      text: widget.anaquel?.descripcion ?? '',
    );
  }

  @override
  void dispose() {
    _nombre.dispose();
    _codigo.dispose();
    _descripcion.dispose();
    super.dispose();
  }

  void _guardar() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop((
      nombre: _nombre.text.trim(),
      codigo: _codigo.text.trim(),
      descripcion: _descripcion.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final editando = widget.anaquel != null;
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text(editando ? 'Editar anaquel' : 'Nuevo anaquel'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GlassTextField(
                controller: _nombre,
                hint: 'Nombre obligatorio (ej. Plomería)',
                icon: Icons.storage_rounded,
                autofocus: true,
                textInputAction: TextInputAction.next,
                validator: (valor) => (valor ?? '').trim().isEmpty
                    ? 'Escribe el nombre del anaquel.'
                    : null,
              ),
              const SizedBox(height: 8),
              GlassTextField(
                controller: _codigo,
                hint: 'Código / etiqueta (opcional, ej. A-1)',
                icon: Icons.tag_rounded,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 8),
              GlassTextField(
                controller: _descripcion,
                hint: 'Descripción (opcional)',
                icon: Icons.notes_rounded,
                maxLines: 2,
                minLines: 1,
                keyboardType: TextInputType.multiline,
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
        TextButton(
          onPressed: _guardar,
          child: Text(editando ? 'Guardar' : 'Crear'),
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
  late List<Anaquel> _lista;
  bool _ocupado = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lista = List<Anaquel>.from(widget.anaqueles);
    _ordenar();
  }

  void _ordenar() {
    _lista.sort((a, b) {
      final porOrden = a.orden.compareTo(b.orden);
      if (porOrden != 0) return porOrden;
      return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    });
  }

  Future<void> _agregar() async {
    final datos = await _AnaquelFormDialog.show(context);
    if (!mounted || datos == null) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final creado = await widget.api.crearAnaquel(
        datos.nombre,
        codigo: datos.codigo,
        descripcion: datos.descripcion,
      );
      if (!mounted) return;
      setState(() {
        _lista = [..._lista, creado];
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
        _error = 'No se pudo crear el anaquel.';
        _ocupado = false;
      });
    }
  }

  Future<void> _editar(Anaquel anaquel) async {
    final datos = await _AnaquelFormDialog.show(context, anaquel: anaquel);
    if (!mounted || datos == null) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final actualizado = await widget.api.actualizarAnaquel(
        anaquel.id,
        datos.nombre,
        codigo: datos.codigo,
        descripcion: datos.descripcion,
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
        _error = 'No se pudo editar el anaquel.';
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
          anaquel.productos > 0
              ? 'El anaquel "${anaquel.nombre}" tiene '
                    '${anaquel.productos} producto(s) asignados. '
                    'Los productos NO se borrarán: quedarán sin anaquel.'
              : 'Se eliminará "${anaquel.nombre}". No tiene productos '
                    'asignados.',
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
          const Icon(
            Icons.storage_rounded,
            color: AppTheme.acentoHardware,
            size: 22,
          ),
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
              GlassButton(
                label: '+ Nuevo anaquel',
                icon: Icons.add_rounded,
                filled: true,
                tint: AppTheme.acentoHardware,
                foreground: AppTheme.onAccentForMode('hardware'),
                fontSize: 13.5,
                padding: const EdgeInsets.symmetric(vertical: 11),
                loading: _ocupado,
                onPressed: _ocupado ? null : _agregar,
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
                            constraints: const BoxConstraints(minHeight: 56),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            anaquel.nombre,
                                            style: const TextStyle(
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.ivory,
                                            ),
                                          ),
                                          if ((anaquel.codigo ?? '').isNotEmpty)
                                            GlassChip(
                                              label: anaquel.codigo!,
                                              color: AppTheme.acentoHardware,
                                              textColor: AppTheme.ivory,
                                              fontSize: 9.5,
                                            ),
                                        ],
                                      ),
                                      if ((anaquel.descripcion ?? '')
                                          .isNotEmpty)
                                        Text(
                                          anaquel.descripcion!,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: AppTheme.mint,
                                          ),
                                        ),
                                      Text(
                                        '${anaquel.productos} producto(s)',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.acentoHardware,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                GlassIconButton(
                                  icon: Icons.edit_outlined,
                                  size: 36,
                                  iconSize: 18,
                                  color: AppTheme.sand,
                                  tooltip: 'Editar anaquel',
                                  onPressed: _ocupado
                                      ? null
                                      : () => _editar(anaquel),
                                ),
                                GlassIconButton(
                                  icon: Icons.delete_outline_rounded,
                                  size: 36,
                                  iconSize: 18,
                                  color: AppTheme.roseMuted,
                                  tooltip: 'Borrar anaquel',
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

/// Alta/edición de un producto de ferretería con su anaquel.
class _ResultadoProductoHardware {
  const _ResultadoProductoHardware.updated(
    this.producto, {
    this.soloCodigo = false,
  }) : eliminado = false;
  const _ResultadoProductoHardware.deleted(this.producto)
    : eliminado = true,
      soloCodigo = false;

  final Producto producto;
  final bool eliminado;

  /// `true` si solo se guardó el código escaneado.
  final bool soloCodigo;
}

class _ProductoHardwareDialog extends StatefulWidget {
  const _ProductoHardwareDialog({
    required this.api,
    required this.anaqueles,
    this.producto,
  });

  final ApiService api;
  final List<Anaquel> anaqueles;
  final Producto? producto;

  static Future<_ResultadoProductoHardware?> show(
    BuildContext context, {
    required ApiService api,
    required List<Anaquel> anaqueles,
    Producto? producto,
  }) {
    return showDialog<_ResultadoProductoHardware>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => _ProductoHardwareDialog(
        api: api,
        anaqueles: anaqueles,
        producto: producto,
      ),
    );
  }

  @override
  State<_ProductoHardwareDialog> createState() =>
      _ProductoHardwareDialogState();
}

class _ProductoHardwareDialogState extends State<_ProductoHardwareDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _marca = TextEditingController();
  final _medida = TextEditingController();
  final _ubicacion = TextEditingController();
  final _precio = TextEditingController();
  final _cantidad = TextEditingController(text: '1');
  final _proveedor = TextEditingController();
  final _minimo = TextEditingController();
  final _codigo = TextEditingController();

  late List<Anaquel> _anaqueles;
  String? _shelfId;
  String _unidad = 'pza';
  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _anaqueles = List<Anaquel>.from(widget.anaqueles);
    final producto = widget.producto;
    if (producto != null) {
      _nombre.text = producto.nombre;
      _marca.text = producto.marca ?? '';
      _medida.text = producto.medida ?? '';
      _ubicacion.text = producto.ubicacion ?? '';
      _precio.text = producto.precioVenta == 0
          ? ''
          : producto.precioVenta.toStringAsFixed(2);
      _cantidad.text = producto.cantidad.toString();
      _proveedor.text = producto.proveedor ?? '';
      _codigo.text = producto.barcode ?? '';
      _minimo.text = producto.minimo == null
          ? ''
          : producto.minimo!.toStringAsFixed(1);
      _shelfId = producto.shelfId;
      _unidad = producto.unidad;
    }
    // Evita valores fuera de catálogo (anaquel borrado o unidad antigua).
    if (_shelfId != null && !_anaqueles.any((a) => a.id == _shelfId)) {
      _shelfId = null;
    }
    const unidades = {'pza', 'metro', 'kg', 'litro', 'caja', 'bulto'};
    if (!unidades.contains(_unidad)) _unidad = 'pza';
  }

  @override
  void dispose() {
    _nombre.dispose();
    _marca.dispose();
    _medida.dispose();
    _ubicacion.dispose();
    _precio.dispose();
    _cantidad.dispose();
    _proveedor.dispose();
    _minimo.dispose();
    _codigo.dispose();
    super.dispose();
  }

  Future<void> _escanearCodigo() async {
    final codigo = await AssignBarcodeDialog.show(
      context,
      productoNombre: _nombre.text.trim().isEmpty
          ? (widget.producto?.nombre ?? 'este producto')
          : _nombre.text.trim(),
    );
    if (!mounted || codigo == null || codigo.trim().isEmpty) return;
    final limpio = codigo.trim();
    final producto = widget.producto;
    if (producto == null) {
      // Producto nuevo: solo se prellena el campo; se guarda con el formulario.
      setState(() => _codigo.text = limpio);
      return;
    }
    // Producto existente: guarda el código al instante y cierra el diálogo.
    setState(() {
      _guardando = true;
      _error = null;
      _codigo.text = limpio;
    });
    try {
      final actualizado = await widget.api.actualizarProductoCampos(
        producto.id,
        {'barcode': limpio},
      );
      if (!mounted) return;
      Navigator.of(
        context,
      ).pop(_ResultadoProductoHardware.updated(actualizado, soloCodigo: true));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'No se pudo guardar el código. Intenta de nuevo.',
      );
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _eliminar() async {
    final producto = widget.producto;
    if (producto == null) return;
    final confirmado = await ConfirmDeleteDialog.show(
      context,
      title: '¿Eliminar ${producto.nombre}?',
      message:
          'El producto se borrará del inventario. Esta acción no se puede deshacer.',
    );
    if (!mounted || !confirmado) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      await widget.api.eliminarProducto(producto.id);
      if (!mounted) return;
      Navigator.of(context).pop(_ResultadoProductoHardware.deleted(producto));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'No se pudo eliminar el producto. Intenta de nuevo.',
      );
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _crearAnaquelRapido() async {
    final datos = await _AnaquelFormDialog.show(context);
    if (!mounted || datos == null) return;
    try {
      final creado = await widget.api.crearAnaquel(
        datos.nombre,
        codigo: datos.codigo,
        descripcion: datos.descripcion,
      );
      if (!mounted) return;
      setState(() {
        _anaqueles = [..._anaqueles, creado];
        _shelfId = creado.id;
        _error = null;
      });
      await AnaquelesCache.guardar(
        storeId: ApiConfig.storeId ?? 'anon',
        businessMode: 'hardware',
        anaqueles: _anaqueles,
      );
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final precio = parseDecimal(_precio.text);
    final cantidad = int.tryParse(_cantidad.text.trim());
    if (precio == null || precio < 0) {
      setState(() => _error = 'El precio debe ser un número válido.');
      return;
    }
    if (cantidad == null || cantidad < 0) {
      setState(() => _error = 'La cantidad debe ser un entero válido.');
      return;
    }
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final Producto guardado;
      if (widget.producto == null) {
        guardado = await widget.api.crearProducto(
          ProductoInput(
            nombre: _nombre.text.trim(),
            cantidad: cantidad,
            precioVenta: precio,
            categoria: 'Ferretería',
            marca: _texto(_marca),
            medida: _texto(_medida),
            ubicacion: _texto(_ubicacion),
            shelfId: _shelfId,
            unidad: _unidad,
            proveedor: _texto(_proveedor),
            minimo: parseDecimal(_minimo.text),
            barcode: _texto(_codigo),
            modulo: 'hardware',
          ),
        );
      } else {
        final cambios = <String, dynamic>{
          'nombre': _nombre.text.trim(),
          'cantidad': cantidad,
          'precio_venta': precio,
          'categoria': 'Ferretería',
          'modulo': 'hardware',
          'brand': _texto(_marca),
          'size_spec': _texto(_medida),
          'location': _texto(_ubicacion),
          'shelf_id': _shelfId,
          'unit_type': _unidad,
          'supplier': _texto(_proveedor),
          'min_stock': parseDecimal(_minimo.text),
        };
        final codigoEditar = _texto(_codigo);
        if (codigoEditar != null) {
          cambios['barcode'] = codigoEditar;
        }
        guardado = await widget.api.actualizarProductoCampos(
          widget.producto!.id,
          cambios,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(_ResultadoProductoHardware.updated(guardado));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo guardar el producto.');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  String? _texto(TextEditingController controlador) {
    final limpio = controlador.text.trim();
    return limpio.isEmpty ? null : limpio;
  }

  Widget _selector({
    required String etiqueta,
    required IconData icono,
    required String valor,
    required List<(String, String)> opciones,
    required ValueChanged<String> onChanged,
    Widget? extra,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.velvetSurface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          Icon(icono, size: 18, color: AppTheme.mint),
          const SizedBox(width: 8),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: valor,
                isExpanded: true,
                dropdownColor: AppTheme.glassSurface,
                style: const TextStyle(
                  color: AppTheme.ivory,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
                hint: Text(
                  etiqueta,
                  style: const TextStyle(color: AppTheme.mint, fontSize: 13.5),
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
              ),
            ),
          ),
          ?extra,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editando = widget.producto != null;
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
                          editando ? 'Editar producto' : 'Nuevo producto',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                      ),
                      if (editando)
                        GlassIconButton(
                          icon: Icons.delete_outline_rounded,
                          color: AppTheme.danger,
                          tooltip: 'Eliminar producto',
                          onPressed: _guardando ? null : _eliminar,
                        ),
                      if (editando) const SizedBox(width: 6),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: _guardando
                            ? null
                            : () => Navigator.of(context).pop(),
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
                    hint: 'Nombre del producto',
                    icon: Icons.handyman_rounded,
                    textInputAction: TextInputAction.next,
                    validator: (valor) => (valor ?? '').trim().isEmpty
                        ? 'Escribe el nombre del producto.'
                        : null,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: GlassTextField(
                          controller: _codigo,
                          hint: 'Código de barras (opcional)',
                          icon: Icons.qr_code_2_rounded,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GlassIconButton(
                          icon: Icons.qr_code_scanner_rounded,
                          size: 48,
                          iconSize: 22,
                          color: AppTheme.amber,
                          tooltip: 'Escanear código de barras',
                          onPressed: _guardando ? null : _escanearCodigo,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: GlassTextField(
                          controller: _marca,
                          hint: 'Marca',
                          icon: Icons.sell_outlined,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassTextField(
                          controller: _medida,
                          hint: 'Medida / calibre',
                          icon: Icons.straighten_rounded,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _selector(
                    etiqueta: 'Anaquel / Sección',
                    icono: Icons.storage_rounded,
                    valor: _shelfId ?? '',
                    opciones: [
                      ('', 'Sin asignar'),
                      for (final a in _anaqueles) (a.id, a.etiqueta),
                    ],
                    onChanged: (v) =>
                        setState(() => _shelfId = v.isEmpty ? null : v),
                    extra: GlassIconButton(
                      icon: Icons.add_rounded,
                      size: 32,
                      iconSize: 18,
                      color: AppTheme.acentoHardware,
                      tooltip: 'Nuevo anaquel',
                      onPressed: _guardando ? null : _crearAnaquelRapido,
                    ),
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: _ubicacion,
                    hint: 'Ubicación libre (ej. Repisa 3)',
                    icon: Icons.place_outlined,
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: GlassTextField(
                          controller: _precio,
                          hint: 'Precio',
                          icon: Icons.payments_outlined,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          validator: (valor) =>
                              parseDecimal(valor ?? '') == null
                              ? 'Precio inválido.'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassTextField(
                          controller: _cantidad,
                          hint: 'Cantidad',
                          icon: Icons.inventory_2_outlined,
                          keyboardType: TextInputType.number,
                          validator: (valor) =>
                              int.tryParse((valor ?? '').trim()) == null
                              ? 'Cantidad inválida.'
                              : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _selector(
                          etiqueta: 'Unidad',
                          icono: Icons.scale_outlined,
                          valor: _unidad,
                          opciones: const [
                            ('pza', 'Pieza'),
                            ('metro', 'Metro'),
                            ('kg', 'Kilogramo'),
                            ('litro', 'Litro'),
                            ('caja', 'Caja'),
                            ('bulto', 'Bulto'),
                          ],
                          onChanged: (v) => setState(() => _unidad = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassTextField(
                          controller: _minimo,
                          hint: 'Mínimo',
                          icon: Icons.warning_amber_rounded,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  GlassTextField(
                    controller: _proveedor,
                    hint: 'Proveedor (opcional)',
                    icon: Icons.local_shipping_outlined,
                    textInputAction: TextInputAction.done,
                  ),
                  const SizedBox(height: 16),
                  GlassButton(
                    label: editando ? 'Guardar cambios' : 'Guardar producto',
                    icon: Icons.save_outlined,
                    filled: true,
                    tint: AppTheme.acentoHardware,
                    foreground: AppTheme.onAccentForMode('hardware'),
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
      ),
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
              (p.barcode ?? '').trim().toLowerCase().contains(term) ||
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
                              Icon(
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
                                style: TextStyle(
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
                              style: TextStyle(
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
                    style: TextStyle(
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
