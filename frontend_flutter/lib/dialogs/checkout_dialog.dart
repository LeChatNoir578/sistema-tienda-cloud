import 'dart:async';
import '../theme/app_colors.dart';

import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../config/screen_theme.dart';
import '../models/cuenta.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/barcode.dart';
import '../utils/voice_order_parser.dart';
import '../utils/formatters.dart';
import '../utils/scan_feedback.dart';
import '../utils/scan_repeat_guard.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/hid_scanner_listener.dart';
import '../widgets/landscape_background.dart';
import '../widgets/scanner_view.dart';
import 'add_product_dialog.dart';
import 'cantidad_dialog.dart';
import 'deduction_dialog.dart';
import 'free_item_dialog.dart';
import 'manual_amount_pad.dart';
import 'voice_order_panel.dart';
import 'search_add_panel.dart';
import '../config/api_config.dart';
import '../services/offline_queue.dart';
import '../services/productos_cache.dart';
import '../services/assistant_bridge.dart';

/// Resultado de la ventana de cobro.
class CheckoutResult {
  const CheckoutResult({this.factura, this.inventarioCambiado = false});

  /// Factura creada cuando el cobro se completó; `null` si solo se cerró.
  final Factura? factura;

  /// `true` si se descontó inventario o se dio de alta un producto.
  final bool inventarioCambiado;
}

enum _Tono { info, ok, aviso, error }

/// Modal Crystal Glass con la cuenta de cobro y escáner continuo.
///
/// Cada código detectado se busca en la API y se agrega a la cuenta sin salir
/// del visor. Al cobrar se crea la factura y el backend descuenta el stock.
class CheckoutDialog extends StatefulWidget {
  const CheckoutDialog({
    super.key,
    required this.api,
    required this.theme,
    required this.cuenta,
    this.catalogo = const <Producto>[],
    this.modulo,
  });

  final ApiService api;
  final ScreenTheme theme;
  final Cuenta cuenta;

  /// Catálogo local en memoria para la pistola escáner (sin ir al servidor).
  final List<Producto> catalogo;

  /// Inventario del módulo activo (retail, hardware...).
  final String? modulo;

  static Future<CheckoutResult?> show(
    BuildContext context, {
    required ApiService api,
    required ScreenTheme theme,
    required Cuenta cuenta,
    List<Producto> catalogo = const <Producto>[],
    String? modulo,
  }) {
    return showDialog<CheckoutResult>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: CheckoutDialog(
          api: api,
          theme: theme,
          cuenta: cuenta,
          catalogo: catalogo,
          modulo: modulo,
        ),
      ),
    );
  }

  @override
  State<CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<CheckoutDialog>
    with WidgetsBindingObserver {
  late final MobileScannerController _controller;

  final TextEditingController _montoController = TextEditingController();

  bool _procesando = false;
  bool _cobrando = false;
  bool _ocupadoAlta = false;
  bool _cerrando = false;
  bool _inventarioCambiado = false;
  bool _flash = false;
  bool _scannerError = false;

  /// Método de captura activo: 'search', 'scanner' o 'manual'.
  String _metodo = 'scanner';

  /// Copia mutable del catálogo local (se amplía al dar de alta códigos).
  late List<Producto> _catalogo;

  /// Concepto precargado para la calculadora (dictado no encontrado).
  String? _conceptoManual;

  /// Último código leído por la cámara (para el badge de estado).
  String? _ultimoCodigo;

  /// Anti-doble escaneo: último código agregado y hora del último frame en que
  /// la cámara lo detectó (aunque se haya ignorado por repetido).
  String? _lastScannedCode;
  DateTime? _lastSeenTime;

  /// Código distinto detectado mientras se consultaba el anterior en la API.
  String? _codigoPendiente;

  /// Timer de seguridad: nunca bloquear el escáner más de 1.5 s.
  Timer? _safetyTimer;
  Timer? _flashTimer;

  /// Olvida [_lastScannedCode] tras 1 s sin verlo en cámara.
  Timer? _scanResetTimer;

  final TextEditingController _codigoManual = TextEditingController();

  Factura? _factura;
  String? _aviso;
  String? _codigoNuevo;
  String? _error;
  _Tono _tono = _Tono.info;
  int _sesion = 0;

  Cuenta get _cuenta => widget.cuenta;

  /// Efectivo recibido; si el campo está vacío se cobra el total exacto.
  double get _montoRecibido {
    final texto = _montoController.text.trim();
    if (texto.isEmpty) {
      return _cuenta.total;
    }
    return parseDecimal(texto) ?? 0;
  }

  double get _cambio {
    final diferencia = _montoRecibido - _cuenta.total;
    return diferencia > 0 ? diferencia : 0;
  }

  bool get _montoValido {
    final texto = _montoController.text.trim();
    if (texto.isEmpty) {
      return true;
    }
    final valor = parseDecimal(texto);
    return valor != null && valor + 0.005 >= _cuenta.total;
  }

  void _usarMontoExacto() {
    setState(() {
      _montoController.text = _cuenta.total.toStringAsFixed(2);
      _error = null;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = createStoreScannerController();
    _catalogo = [...widget.catalogo];
    // Completa el catálogo de escáner desde la caché local (sin esperar red).
    final enCache = ProductosCache.memoria(
      storeId: ApiConfig.storeId ?? 'anon',
      businessMode: ApiConfig.effectiveBusinessMode,
      modulo: widget.modulo ?? 'retail',
    );
    if (enCache != null && enCache.isNotEmpty) {
      final ids = _catalogo.map((p) => p.id).toSet();
      for (final producto in enCache) {
        if (ids.add(producto.id)) _catalogo.add(producto);
      }
    }

    // Mientras el cobro está abierto, el asistente opera esta cuenta.
    AssistantBridge.instance.registrar(
      this,
      AssistantContexto(
        cuenta: _cuenta,
        catalogo: () => _catalogo,
        api: widget.api,
        refrescar: () {
          if (mounted) setState(() {});
        },
        buscar: (texto) {
          setState(() => _metodo = 'search');
        },
        modo: ApiConfig.esModoComida ? 'comida' : 'tienda',
      ),
    );
  }

  @override
  void dispose() {
    AssistantBridge.instance.desregistrar(this);
    WidgetsBinding.instance.removeObserver(this);
    _montoController.dispose();
    _codigoManual.dispose();
    _flashTimer?.cancel();
    _safetyTimer?.cancel();
    _scanResetTimer?.cancel();
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_controller.value.hasCameraPermission) {
      return;
    }
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        if (_controller.value.isRunning) {
          unawaited(_controller.stop().catchError((Object _) {}));
        }
      case AppLifecycleState.resumed:
        final puedeEscanear = _factura == null && !_cobrando && !_ocupadoAlta;
        if (puedeEscanear && !_controller.value.isRunning) {
          unawaited(_controller.start().catchError((Object _) {}));
        }
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_factura != null || _cobrando || _ocupadoAlta || _cerrando) {
      return;
    }
    // Extracción sin bloquear el estado: `firstOrNull?.rawValue?.trim()`.
    final raw = capture.barcodes.firstOrNull?.rawValue?.trim();
    if (raw == null || raw.isEmpty) {
      return;
    }
    final codigo = cleanBarcode(raw);
    if (codigo.isEmpty) {
      return;
    }

    _ultimoCodigo = codigo;
    final ahora = DateTime.now();
    if (!aceptarCodigoEscaneado(
      codigo: codigo,
      ultimoCodigo: _lastScannedCode,
      ultimaVezVisto: _lastSeenTime,
      ahora: ahora,
    )) {
      // Sigue frente a la cámara: refresca la última vez visto y mantiene el
      // bloqueo hasta que el producto se retire al menos 1 segundo.
      _lastSeenTime = ahora;
      _programarOlvidoEscaneo();
      return;
    }

    _lastScannedCode = codigo;
    _lastSeenTime = ahora;
    _programarOlvidoEscaneo();

    if (_procesando) {
      // Otro código mientras se consulta el anterior: se procesa en cuanto
      // termine esa consulta, sin perderlo.
      _codigoPendiente = codigo;
      return;
    }
    _confirmarLectura();
    unawaited(_agregarPorCodigo(codigo));
  }

  /// Olvida el último código cuando la cámara deja de verlo durante 1 s.
  void _programarOlvidoEscaneo() {
    _scanResetTimer?.cancel();
    _scanResetTimer = Timer(kScanAbsenceReset, () {
      _scanResetTimer = null;
      if (!mounted) {
        return;
      }
      if (!debeOlvidarCodigoEscaneado(
        ultimaVezVisto: _lastSeenTime,
        ahora: DateTime.now(),
      )) {
        return;
      }
      _lastScannedCode = null;
      _lastSeenTime = null;
    });
  }

  /// Cancela el bloqueo actual de escaneo (cambio de venta / cierre).
  void _limpiarBloqueoEscaneo() {
    _scanResetTimer?.cancel();
    _scanResetTimer = null;
    _lastScannedCode = null;
    _lastSeenTime = null;
    _codigoPendiente = null;
  }

  /// Lanza la consulta de un código que quedó esperando turno.
  void _procesarPendiente() {
    final codigo = _codigoPendiente;
    _codigoPendiente = null;
    if (codigo == null ||
        !mounted ||
        _factura != null ||
        _cobrando ||
        _ocupadoAlta ||
        _cerrando ||
        _procesando) {
      return;
    }
    _confirmarLectura();
    unawaited(_agregarPorCodigo(codigo));
  }

  /// Destello verde + vibración + bip corto al leer un código válido.
  void _confirmarLectura() {
    _flashTimer?.cancel();
    if (mounted) {
      setState(() => _flash = true);
    }
    _flashTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        setState(() => _flash = false);
      }
    });
    scanFeedback();
  }

  /// Respaldo manual: teclear el código completo o los últimos dígitos.
  void _procesarManual(String valor) {
    final codigo = cleanBarcode(valor);
    _codigoManual.clear();
    if (codigo.isEmpty || _procesando) {
      return;
    }
    FocusScope.of(context).unfocus();
    _confirmarLectura();
    unawaited(_agregarPorCodigo(codigo));
  }

  Future<void> _agregarPorCodigo(String codigo) async {
    final limpio = cleanBarcode(codigo);
    if (limpio.isEmpty) return;

    // Despacho optimista: si el código está en el catálogo cacheado se agrega
    // al carrito al instante, sin spinner ni viaje a la API.
    final local = searchLocalCatalog(_catalogo, limpio);
    if (local != null) {
      _cuenta.agregar(local);
      setState(() {
        _error = null;
        _scannerError = false;
        _codigoNuevo = null;
        _aviso = '+1 ${local.nombre}';
        _tono = _Tono.ok;
      });
      unawaited(HapticFeedback.mediumImpact());
      return;
    }

    _procesando = true;
    _safetyTimer?.cancel();
    _safetyTimer = Timer(const Duration(milliseconds: 1500), () {
      _safetyTimer = null;
      _procesando = false;
      if (mounted) {
        setState(() {});
      }
      _procesarPendiente();
    });
    setState(() {
      _error = null;
      _scannerError = false;
      _codigoNuevo = null;
      _aviso = 'Buscando $limpio...';
      _tono = _Tono.info;
    });

    try {
      final producto = await widget.api.buscarPorCodigo(limpio);
      if (!mounted) {
        return;
      }
      if (producto == null) {
        setState(() {
          _aviso = 'Código $limpio no registrado';
          _tono = _Tono.aviso;
          _codigoNuevo = limpio;
        });
        unawaited(HapticFeedback.mediumImpact());
        return;
      }

      _catalogo.add(producto);
      _cuenta.agregar(producto);
      unawaited(
        ProductosCache.actualizarProducto(
          storeId: ApiConfig.storeId ?? 'anon',
          businessMode: ApiConfig.effectiveBusinessMode,
          modulo: widget.modulo ?? 'retail',
          producto: producto,
        ),
      );
      setState(() {
        // Sin validación de stock: siempre se agrega.
        _aviso = '+1 ${producto.nombre}';
        _tono = _Tono.ok;
        _codigoNuevo = null;
      });
      unawaited(HapticFeedback.mediumImpact());
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      final noAutorizado = error.esNoAutorizado;
      setState(() {
        _aviso = null;
        _tono = _Tono.error;
        _scannerError = !noAutorizado;
        _error = noAutorizado
            ? 'Tu sesión expiró. Cierra esta ventana e inicia sesión de nuevo.'
            : error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _aviso = null;
        _tono = _Tono.error;
        _scannerError = true;
        _error = 'No se pudo consultar el código. Revisa tu conexión.';
      });
    } finally {
      // Siempre restablecer el bloqueo (también tras 404 o error de red).
      _safetyTimer?.cancel();
      _safetyTimer = null;
      _procesando = false;
      if (mounted) {
        setState(() {});
      }
      _procesarPendiente();
    }
  }

  Future<void> _darDeAlta() async {
    final codigo = _codigoNuevo;
    if (codigo == null || _ocupadoAlta || _cobrando) {
      return;
    }
    setState(() => _ocupadoAlta = true);
    try {
      await _controller.stop();
    } catch (_) {
      // La cámara puede estar ya detenida.
    }
    if (!mounted) {
      return;
    }

    final creado = await AddProductDialog.show(
      context,
      api: widget.api,
      theme: widget.theme,
      initialCodigo: codigo,
    );
    if (!mounted) {
      return;
    }

    setState(() {
      _ocupadoAlta = false;
      _codigoNuevo = null;
      if (creado == null) {
        _aviso =
            'Alta cancelada. Escanea otro código o escríbelo en el '
            'buscador.';
        _tono = _Tono.info;
      } else {
        _inventarioCambiado = true;
        final agregado = _cuenta.agregar(creado);
        _aviso = agregado
            ? '${creado.nombre} registrado y agregado a la cuenta.'
            : '${creado.nombre} registrado sin existencias para vender.';
        _tono = agregado ? _Tono.ok : _Tono.aviso;
      }
      _sesion += 1;
    });
  }

  void _sumar(CuentaItem item) {
    if (item.isFreeItem) {
      return;
    }
    _cuenta.sumar(item);
    setState(() {
      _error = null;
      _aviso = '${item.producto.nombre}: ${item.cantidad} en la cuenta.';
      _tono = _Tono.ok;
    });
  }

  void _restar(CuentaItem item) {
    final nombre = item.producto.nombre;
    setState(() {
      _error = null;
      _cuenta.restar(item);
      if (item.isFreeItem || item.cantidad <= 0) {
        _aviso = '$nombre salió de la cuenta.';
      } else {
        _aviso = '$nombre: ${item.cantidad} en la cuenta.';
      }
      _tono = _Tono.info;
    });
  }

  /// Abre el diálogo numérico para fijar la cantidad de un renglón.
  Future<void> _abrirCantidadRenglon(CuentaItem item) async {
    if (item.isFreeItem || _cobrando) {
      return;
    }
    final cantidad = await CantidadDialog.show(
      context,
      nombre: item.producto.nombre,
      precio: item.producto.precioVenta,
      inicial: item.cantidad,
      // Sin tope de stock por ahora.
      theme: widget.theme,
    );
    if (!mounted || cantidad == null) {
      return;
    }
    setState(() {
      _error = null;
      _cuenta.fijarCantidad(item, cantidad);
      _aviso = '${item.producto.nombre}: ${item.cantidad} en la cuenta.';
      _tono = _Tono.ok;
    });
  }

  /// Elimina el renglón completo de la cuenta.
  void _quitarRenglon(CuentaItem item) {
    setState(() {
      _error = null;
      _cuenta.quitar(item);
      _aviso = '${item.producto.nombre} eliminado de la cuenta.';
      _tono = _Tono.info;
    });
  }

  /// Código recibido de la pistola escáner (teclado HID).
  Future<void> _onHidScanned(String raw) async {
    final codigo = cleanBarcode(raw);
    if (codigo.isEmpty) {
      return;
    }
    final producto = searchLocalCatalog(_catalogo, codigo);
    if (producto == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Código no registrado: $codigo'),
            action: SnackBarAction(
              label: 'Dar de alta',
              onPressed: () => _darDeAltaCodigo(codigo),
            ),
          ),
        );
      return;
    }
    if (producto.faltaPrecio) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${producto.nombre} no tiene precio. Edítalo primero.'),
        ),
      );
      return;
    }
    _cuenta.agregar(producto);
    setState(() {
      _error = null;
      _aviso =
          '${producto.nombre} agregado · ${formatMoney(_cuenta.total)} en total.';
      _tono = _Tono.ok;
    });
    scanFeedback();
  }

  /// Da de alta el código leído por la pistola y lo agrega a la cuenta.
  Future<void> _darDeAltaCodigo(String codigo) async {
    final creado = await AddProductDialog.show(
      context,
      api: widget.api,
      theme: widget.theme,
      initialCodigo: codigo,
    );
    if (!mounted || creado == null) {
      return;
    }
    setState(() {
      _catalogo.add(creado);
      _cuenta.agregar(creado);
      _aviso = '${creado.nombre} registrado y agregado a la cuenta.';
      _tono = _Tono.ok;
    });
  }

  /// Agrega a la cuenta los productos detectados por dictado.
  void _agregarDictado(List<VoiceCartItem> items) {
    setState(() {
      _error = null;
      for (final item in items) {
        _cuenta.agregar(
          item.producto,
          cantidad: item.cantidad,
          metodo: 'search',
        );
      }
      _aviso =
          '${items.length} producto(s) dictado(s) agregados · '
          '${formatMoney(_cuenta.total)} en total.';
      _tono = _Tono.ok;
    });
    scanFeedback();
  }

  /// Pasa un texto dictado no encontrado a la calculadora manual.
  void _usarMontoManual(String texto) {
    setState(() {
      _conceptoManual = texto;
      _metodo = 'manual';
    });
  }

  /// Da de alta un producto dictado (formulario completo) y lo agrega.
  Future<bool> _crearDesdeDictado(String texto) async {
    final creado = await AddProductDialog.show(
      context,
      api: widget.api,
      theme: widget.theme,
      initialNombre: texto,
    );
    if (!mounted || creado == null) {
      return false;
    }
    setState(() {
      _catalogo.add(creado);
      _cuenta.agregar(creado);
      _aviso = '${creado.nombre} registrado y agregado a la cuenta.';
      _tono = _Tono.ok;
    });
    return true;
  }

  /// Agrega un monto tecleado a mano como renglón libre de la cuenta.
  void _agregarMontoManual(double monto, String concepto) {
    setState(() {
      _error = null;
      _cuenta.agregarLibre(nombre: concepto, monto: monto);
      _aviso = '$concepto · ${formatMoney(monto)} agregado a la cuenta.';
      _tono = _Tono.ok;
    });
    unawaited(HapticFeedback.selectionClick());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            '$concepto · ${formatMoney(monto)} agregado '
            '(${formatMoney(_cuenta.total)} en total)',
          ),
        ),
      );
  }

  /// Abre el diálogo de producto libre / a granel (sin código, sin stock).
  Future<void> _abrirProductoLibre() async {
    if (_cobrando) {
      return;
    }
    final resultado = await FreeItemDialog.show(
      context,
      api: widget.api,
      theme: widget.theme,
    );
    if (!mounted || resultado == null) {
      return;
    }
    setState(() {
      _error = null;
      _cuenta.agregarLibre(
        nombre: resultado.nombre,
        monto: resultado.monto,
        pesoKg: resultado.pesoKg,
      );
      _aviso = resultado.pesoKg != null
          ? '${resultado.nombre} · ${resultado.pesoKg!.toStringAsFixed(3)} kg '
                '· ${formatMoney(resultado.monto)}'
          : '${resultado.nombre} · ${formatMoney(resultado.monto)}';
      _tono = _Tono.ok;
    });
    unawaited(HapticFeedback.selectionClick());
  }

  /// Abre el diálogo rápido para restar un monto al total.
  Future<void> _abrirRestar() async {
    if (_cuenta.vacia || _cobrando) {
      return;
    }
    final deduccion = await DeductionDialog.show(
      context,
      theme: widget.theme,
      subtotal: _cuenta.subtotal,
    );
    if (!mounted || deduccion == null) {
      return;
    }
    setState(() {
      _error = null;
      _cuenta.agregarDeduccion(deduccion);
      _aviso =
          'Resta aplicada: -${formatMoney(deduccion.monto)} '
          '(${deduccion.motivo}).';
      _tono = _Tono.ok;
    });
    unawaited(HapticFeedback.selectionClick());
  }

  void _quitarDeduccion(Deduccion deduccion) {
    setState(() {
      _error = null;
      _cuenta.quitarDeduccion(deduccion);
      _aviso = 'Resta eliminada: ${deduccion.motivo}.';
      _tono = _Tono.info;
    });
  }

  /// Cambia entre búsqueda y escáner liberando la cámara cuando no se usa.
  Future<void> _cambiarMetodo(String metodo) async {
    if (_metodo == metodo) {
      return;
    }
    setState(() => _metodo = metodo);
    if (metodo != 'scanner') {
      // Libera la cámara al salir del escáner (batería y RAM).
      try {
        await _controller.stop();
      } catch (_) {
        // La cámara puede estar ya detenida.
      }
    } else {
      try {
        if (!_controller.value.isRunning) {
          await _controller.start();
        }
      } catch (_) {
        // El visor reintenta al reconstruirse.
      }
    }
  }

  Future<void> _cobrar() async {
    if (_cuenta.vacia || _cobrando) {
      return;
    }
    if (!_montoValido) {
      setState(() {
        _error = 'El efectivo recibido no cubre el total de la cuenta.';
      });
      return;
    }
    final recibido = _montoRecibido;
    setState(() {
      _cobrando = true;
      _error = null;
    });
    try {
      await _controller.stop();
    } catch (_) {
      // La cámara puede estar ya detenida.
    }

    final items = _cuenta.items
        .map(
          (item) => item.isFreeItem
              ? FacturaItem(
                  // Producto libre / a granel: sin código, sin inventario.
                  productoId: null,
                  nombre: item.producto.nombre,
                  cantidad: 1,
                  precioUnitario: item.subtotal,
                  isFreeItem: true,
                  pesoKg: item.pesoKg,
                )
              : FacturaItem(
                  productoId: item.producto.id,
                  barcode: item.producto.barcode,
                  nombre: item.producto.nombre,
                  cantidad: item.cantidad,
                  precioUnitario: item.producto.precioVenta,
                ),
        )
        .toList();

    try {
      final factura = await widget.api.cobrarVenta(
        items,
        montoRecibido: recibido,
        deducciones: _cuenta.deducciones,
        entryMethod: _cuenta.entryMethod,
      );
      if (!mounted) {
        return;
      }
      _cuenta.limpiar();
      _montoController.clear();
      setState(() {
        _cobrando = false;
        _factura = factura;
        _inventarioCambiado = true;
        _aviso = null;
        _codigoNuevo = null;
        _tono = _Tono.ok;
      });
      unawaited(HapticFeedback.heavyImpact());
    } on ApiException catch (error) {
      // Sin conexión / servidor dormido: la venta se guarda para subirla.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('create_invoice', {
          'items': items.map((item) => item.toJson()).toList(),
          if (_cuenta.deducciones.isNotEmpty)
            'deductions': _cuenta.deducciones
                .map((resta) => resta.toJson())
                .toList(),
          if (recibido > 0) 'monto_recibido': recibido,
          'entry_method': _cuenta.entryMethod ?? 'search',
        });
        if (!mounted) {
          return;
        }
        _cuenta.limpiar();
        _montoController.clear();
        setState(() {
          _cobrando = false;
          _aviso =
              'Sin conexión: venta guardada. Se enviará al reconectar '
              '(${OfflineQueue.instance.pendientes.value} pendientes).';
          _tono = _Tono.ok;
          _sesion += 1;
        });
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _cobrando = false;
        _error = error.esNoAutorizado
            ? 'Tu sesión expiró. Cierra esta ventana e inicia sesión de nuevo.'
            : error.message;
        _sesion += 1;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _cobrando = false;
        _error = 'No se pudo cobrar. Revisa tu conexión e intenta de nuevo.';
        _sesion += 1;
      });
    }
  }

  void _nuevaVenta() {
    _montoController.clear();
    _limpiarBloqueoEscaneo();
    setState(() {
      _factura = null;
      _error = null;
      _aviso = 'Cuenta nueva. Escanea el primer producto.';
      _tono = _Tono.info;
      _sesion += 1;
    });
  }

  Future<void> _cerrar() async {
    if (_cerrando) {
      return;
    }
    _cerrando = true;
    try {
      await _controller.stop();
    } catch (_) {
      // La cámara puede estar ya detenida.
    }
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(
      CheckoutResult(
        factura: _factura,
        inventarioCambiado: _inventarioCambiado,
      ),
    );
  }

  Color get _tonoColor {
    switch (_tono) {
      case _Tono.ok:
        return AppTheme.success;
      case _Tono.aviso:
        return AppTheme.warning;
      case _Tono.error:
        return AppTheme.danger;
      case _Tono.info:
        return AppTheme.accentBlue;
    }
  }

  IconData get _tonoIcon {
    switch (_tono) {
      case _Tono.ok:
        return Icons.check_circle_outline_rounded;
      case _Tono.aviso:
        return Icons.info_outline_rounded;
      case _Tono.error:
        return Icons.error_outline_rounded;
      case _Tono.info:
        return Icons.qr_code_scanner_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final alto = MediaQuery.sizeOf(context).height * 0.94;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 940, maxHeight: alto),
        child: GlassContainer(
          padding: const EdgeInsets.all(16),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildEncabezado(),
              const SizedBox(height: 12),
              Divider(
                color: AppColors.cautiousBlue.withValues(alpha: 0.12),
                height: 1,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: _factura == null
                    ? _buildContenido()
                    : _buildExito(_factura!),
              ),
              if (_factura == null) ...[
                const SizedBox(height: 8),
                _buildBarraCobro(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Botón principal fijo abajo con el monto en grande.
  Widget _buildBarraCobro() {
    return GlassContainer(
      padding: const EdgeInsets.all(8),
      borderRadius: 18,
      blur: 0,
      showShadow: false,
      child: GlassButton(
        label: _cuenta.vacia
            ? 'COBRAR'
            : 'COBRAR ${formatMoney(_cuenta.total)}',
        icon: Icons.payments_rounded,
        primary: true,
        primaryColor: AppTheme.countryAccent,
        fontSize: 18,
        padding: const EdgeInsets.symmetric(vertical: 20),
        loading: _cobrando,
        onPressed: _cuenta.vacia || _cobrando || !_montoValido ? null : _cobrar,
      ),
    );
  }

  Widget _buildEncabezado() {
    final exito = _factura != null;
    return Row(
      children: [
        GlassIcon(
          icon: exito
              ? Icons.check_circle_outline_rounded
              : Icons.point_of_sale_rounded,
          size: 50,
          iconSize: 24,
          color: exito ? AppTheme.success : AppTheme.countryAccent,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                exito ? 'Venta registrada' : 'Cuenta de cobro',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                exito
                    ? 'El inventario ya se actualizó en la nube'
                    : 'Escanea, revisa la cuenta y cobra',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.cautiousBlue.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ),
        if (!exito)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassChip(
              label: '${_cuenta.unidades} u.',
              icon: Icons.shopping_cart_outlined,
              color: _cuenta.vacia
                  ? AppColors.cautiousBlue
                  : AppTheme.countryAccent,
              textColor: _cuenta.vacia
                  ? AppColors.calmingSpace
                  : AppTheme.countryAccent,
              fontSize: 12,
            ),
          ),
        GlassIconButton(
          icon: Icons.close_rounded,
          tooltip: 'Cerrar cobro',
          onPressed: _cobrando || _cerrando ? null : _cerrar,
        ),
      ],
    );
  }

  Widget _buildContenido() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final ancho = constraints.maxWidth >= 720;
        final altoScanner = ancho ? 300.0 : 200.0;

        final metodo = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            MethodSelector(selected: _metodo, onChanged: _cambiarMetodo),
            const SizedBox(height: 10),
            if (_metodo == 'search')
              SearchAddPanel(
                api: widget.api,
                cuenta: _cuenta,
                modulo: widget.modulo,
                onCuentaCambiada: () => setState(() {}),
              )
            else if (_metodo == 'manual')
              ManualAmountPad(
                initialConcept: _conceptoManual,
                onAdd: _agregarMontoManual,
              )
            else if (_metodo == 'dictar')
              VoiceOrderPanel(
                api: widget.api,
                productos: _catalogo,
                onAgregar: _agregarDictado,
                onMontoManual: _usarMontoManual,
                onCrearProducto: _crearDesdeDictado,
                onBuscarEnLinea: (query) async {
                  final encontrados = await widget.api.getProductos(
                    q: query,
                    modulo: widget.modulo,
                  );
                  return encontrados.isEmpty ? null : encontrados.first;
                },
              )
            else
              HidScannerListener(
                enabled: !_cobrando && _factura == null,
                onScanned: _onHidScanned,
                child: _buildEscaner(alto: altoScanner),
              ),
          ],
        );

        if (ancho) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 360, child: SingleChildScrollView(child: metodo)),
              const SizedBox(width: 14),
              Expanded(child: RepaintBoundary(child: _buildCuenta())),
            ],
          );
        }

        // En teléfonos el contenido se desplaza para no cortar la cuenta
        // cuando el teclado o la barra del navegador reducen la altura.
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              metodo,
              const SizedBox(height: 10),
              RepaintBoundary(child: _buildCuenta(compact: true)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEscaner({required double alto}) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 18,
      showShadow: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GlassIcon(
                icon: Icons.qr_code_scanner_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.accentBlue,
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Escáner continuo',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Cada código se suma a la cuenta',
                      style: TextStyle(
                        fontSize: 10,
                        color: AppColors.calmingSpace,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          ScannerView(
            controller: _controller,
            height: alto,
            scannerKey: ValueKey('checkout-scanner-$_sesion'),
            flash: _flash,
            active: !_cobrando && !_ocupadoAlta && !_cerrando,
            connectionError: _scannerError,
            lastCode: _ultimoCodigo,
            onDetect: _onDetect,
          ),
          const SizedBox(height: 9),
          _buildCodigoManual(),
          const SizedBox(height: 9),
          _buildAviso(),
        ],
      ),
    );
  }

  /// Respaldo manual: teclear el código completo o los últimos dígitos.
  Widget _buildCodigoManual() {
    return GlassTextField(
      controller: _codigoManual,
      hint: 'Sin detectar: teclea el código o los últimos dígitos',
      icon: Icons.keyboard_rounded,
      keyboardType: TextInputType.number,
      textInputAction: TextInputAction.done,
      enabled: !_cobrando,
      onSubmitted: _procesarManual,
      suffix: GlassIconButton(
        icon: Icons.arrow_forward_rounded,
        size: 36,
        iconSize: 18,
        color: AppTheme.emeraldGlow,
        tooltip: 'Procesar código',
        onPressed: _cobrando ? null : () => _procesarManual(_codigoManual.text),
      ),
    );
  }

  Widget _buildAviso() {
    final sinAviso = _aviso == null;
    final color = sinAviso ? AppColors.cautiousBlue : _tonoColor;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: sinAviso ? 0.05 : 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                sinAviso ? Icons.info_outline_rounded : _tonoIcon,
                size: 16,
                color: color.withValues(alpha: sinAviso ? 0.65 : 1),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  AppSettings.traducirLibre(
                    _aviso ??
                        'Apunta la cámara al código de barras. Puedes '
                            'escanear varios productos seguidos.',
                  ),
                  style: TextStyle(
                    fontSize: 11.8,
                    height: 1.35,
                    fontWeight: sinAviso ? FontWeight.w400 : FontWeight.w600,
                    color: sinAviso
                        ? AppColors.cautiousBlue.withValues(alpha: 0.66)
                        : AppColors.cautiousBlue,
                  ),
                ),
              ),
            ],
          ),
          if (_codigoNuevo != null) ...[
            const SizedBox(height: 8),
            GlassButton(
              label: 'Registrar ahora',
              icon: Icons.add_rounded,
              loading: _ocupadoAlta,
              onPressed: _ocupadoAlta ? null : _darDeAlta,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCuenta({bool compact = false}) {
    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      showShadow: false,
      child: Column(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GlassIcon(
                icon: Icons.receipt_long_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.accent,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Productos a cobrar',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      _cuenta.vacia
                          ? 'Aún no hay productos'
                          : '${_cuenta.renglones} renglones · '
                                '${_cuenta.unidades} unidades',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.58),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (compact)
            SizedBox(height: 160, child: _buildLista())
          else
            Expanded(child: _buildLista()),
          const SizedBox(height: 10),
          _buildProductoLibre(),
          const SizedBox(height: 8),
          Divider(color: AppTheme.glassBorder, height: 1),
          const SizedBox(height: 10),
          _buildDesglose(),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  'TOTAL A PAGAR',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.mint.withValues(alpha: 0.85),
                  ),
                ),
              ),
              Text(
                formatMoney(_cuenta.total),
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  height: 1,
                  letterSpacing: -0.8,
                  color: AppTheme.countryAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          GlassContainer(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            borderRadius: 14,
            showShadow: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                GlassTextField(
                  controller: _montoController,
                  hint: 'Efectivo recibido (opcional)',
                  icon: Icons.payments_outlined,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  enabled: !_cuenta.vacia && !_cobrando,
                  onChanged: (_) => setState(() => _error = null),
                  suffix: GlassIconButton(
                    icon: Icons.price_check_rounded,
                    size: 36,
                    iconSize: 18,
                    tooltip: 'Usar el total exacto',
                    onPressed: _cuenta.vacia || _cobrando
                        ? null
                        : _usarMontoExacto,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'CAMBIO',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: AppColors.cautiousBlue.withValues(alpha: 0.62),
                        ),
                      ),
                    ),
                    Text(
                      formatMoney(_cambio),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: _cambio > 0
                            ? AppTheme.emeraldGlow
                            : AppTheme.mint,
                      ),
                    ),
                  ],
                ),
                if (!_montoValido)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'El efectivo recibido no cubre el total.',
                      style: TextStyle(color: AppTheme.danger, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            GlassErrorBox(message: _error!),
          ],
        ],
      ),
    );
  }

  /// Botón grande + Producto Libre / Granel y acceso rápido a los guardados.
  Widget _buildProductoLibre() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        GlassButton(
          label: '+ Monto rápido / Granel',
          icon: Icons.shopping_bag_outlined,
          primary: true,
          fontSize: 16,
          padding: const EdgeInsets.symmetric(vertical: 17),
          onPressed: _cobrando ? null : _abrirProductoLibre,
        ),
      ],
    );
  }

  /// Subtotal, botón de resta y renglones de restas aplicadas.
  Widget _buildDesglose() {
    final deducciones = _cuenta.deducciones;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Subtotal',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.mint.withValues(alpha: 0.9),
                ),
              ),
            ),
            Text(
              formatMoney(_cuenta.subtotal),
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppTheme.ivory,
              ),
            ),
          ],
        ),
        for (final deduccion in deducciones) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.terracotta.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.terracotta.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '- ${formatMoney(deduccion.monto)} (${deduccion.motivo})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.terracottaLight,
                    ),
                  ),
                ),
                GlassIconButton(
                  icon: Icons.close_rounded,
                  size: 40,
                  iconSize: 22,
                  color: AppTheme.terracottaLight,
                  tooltip: 'Quitar esta resta',
                  onPressed: _cobrando
                      ? null
                      : () => _quitarDeduccion(deduccion),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        GlassButton(
          label: '- Restar a la cuenta',
          icon: Icons.remove_circle_outline_rounded,
          filled: true,
          tint: AppTheme.terracotta,
          fontSize: 16,
          padding: const EdgeInsets.symmetric(vertical: 17),
          onPressed: _cuenta.vacia || _cobrando ? null : _abrirRestar,
        ),
      ],
    );
  }

  Widget _buildLista() {
    if (_cuenta.vacia) {
      return GlassEmptyState(
        icon: Icons.shopping_cart_outlined,
        title: 'Cuenta vacía',
        message:
            'Escanea un código de barras o usa el buscador del '
            'inventario para comenzar.',
      );
    }

    final items = _cuenta.items;
    return ListView.separated(
      padding: EdgeInsets.zero,
      addAutomaticKeepAlives: false,
      scrollCacheExtent: ScrollCacheExtent.pixels(250),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 7),
      itemBuilder: (context, index) {
        final item = items[index];
        final producto = item.producto;
        return GlassContainer(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          borderRadius: 12,
          showShadow: false,
          // Renglón repetido del carrito: sin BackdropFilter.
          blur: 0,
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
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.isFreeItem
                          ? (item.pesoKg != null
                                ? '${formatMoney(item.subtotal)} · '
                                      '${item.pesoKg!.toStringAsFixed(3)} kg'
                                : '${formatMoney(item.subtotal)} · sin stock')
                          : '${formatMoney(producto.precioVenta)} c/u · '
                                '${formatMoney(item.subtotal)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: AppTheme.mint.withValues(alpha: 0.85),
                      ),
                    ),
                    if (item.isFreeItem) ...[
                      const SizedBox(height: 3),
                      GlassChip(
                        label: 'Libre',
                        icon: Icons.shopping_bag_outlined,
                        color: AppTheme.emeraldGlow,
                        textColor: AppTheme.emeraldGlow,
                        fontSize: 10.5,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.remove_rounded,
                size: 46,
                iconSize: 24,
                color: AppTheme.terracottaLight,
                tooltip: 'Quitar una unidad',
                onPressed: _cobrando ? null : () => _restar(item),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: item.isFreeItem
                      ? null
                      : () => _abrirCantidadRenglon(item),
                  child: Container(
                    width: 44,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xCC334B51),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0x99526A6F)),
                    ),
                    child: Text(
                      '${item.cantidad}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                ),
              ),
              GlassIconButton(
                icon: Icons.add_rounded,
                size: 46,
                iconSize: 24,
                color: AppTheme.emeraldGlow,
                tooltip: 'Agregar una unidad',
                onPressed:
                    _cobrando ||
                        item.isFreeItem ||
                        item.cantidad >= item.disponible
                    ? null
                    : () => _sumar(item),
              ),
              const SizedBox(width: 4),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 46,
                iconSize: 22,
                color: AppTheme.terracottaLight,
                tooltip: 'Eliminar renglón',
                onPressed: _cobrando ? null : () => _quitarRenglon(item),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildExito(Factura factura) {
    final unidades = factura.items.fold<int>(
      0,
      (total, item) => total + item.cantidad,
    );
    return Center(
      child: SingleChildScrollView(
        child: GlassContainer(
          padding: const EdgeInsets.all(22),
          borderRadius: 22,
          showShadow: false,
          borderColor: AppTheme.success.withValues(alpha: 0.42),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.success.withValues(alpha: 0.16),
              AppTheme.deepSurface.withValues(alpha: 0.55),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const GlassIcon(
                icon: Icons.check_circle_outline_rounded,
                size: 74,
                iconSize: 38,
                color: AppTheme.success,
              ),
              const SizedBox(height: 14),
              const Text(
                '¡Venta registrada!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'La factura se guardó y el stock ya se descontó.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.35,
                  color: AppColors.cautiousBlue.withValues(alpha: 0.76),
                ),
              ),
              const SizedBox(height: 16),
              GlassChip(
                label: 'Folio ${factura.folio}',
                icon: Icons.receipt_long_rounded,
                color: AppTheme.accent,
                textColor: AppTheme.accent,
                fontSize: 13,
              ),
              const SizedBox(height: 18),
              Text(
                'TOTAL COBRADO',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: AppColors.cautiousBlue.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                formatMoney(factura.total),
                style: TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  height: 1.05,
                  letterSpacing: -1.2,
                  color: AppTheme.countryAccent,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '${factura.items.length} renglones · $unidades unidades',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.cautiousBlue.withValues(alpha: 0.64),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.velvetSurface.withValues(alpha: 0.60),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.glassBorder),
                ),
                child: Column(
                  children: [
                    _FilaPago(
                      etiqueta: 'Subtotal',
                      valor: formatMoney(factura.subtotal),
                    ),
                    for (final deduccion in factura.deducciones) ...[
                      const SizedBox(height: 4),
                      _FilaPago(
                        etiqueta: 'Resta · ${deduccion.motivo}',
                        valor: '- ${formatMoney(deduccion.monto)}',
                        color: AppTheme.terracottaLight,
                      ),
                    ],
                    const SizedBox(height: 4),
                    _FilaPago(
                      etiqueta: 'Efectivo recibido',
                      valor: formatMoney(factura.montoRecibido),
                    ),
                    const SizedBox(height: 4),
                    _FilaPago(
                      etiqueta: 'Cambio',
                      valor: formatMoney(factura.cambio),
                      color: factura.cambio > 0
                          ? AppTheme.emeraldGlow
                          : AppTheme.ivory,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              GlassButton(
                label: 'Nueva venta',
                icon: Icons.add_shopping_cart_rounded,
                primary: true,
                primaryColor: AppTheme.countryAccent,
                onPressed: _nuevaVenta,
              ),
              const SizedBox(height: 10),
              GlassButton(
                label: 'Cerrar',
                icon: Icons.close_rounded,
                onPressed: _cerrar,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renglón de efectivo recibido / cambio en la pantalla de éxito.
class _FilaPago extends StatelessWidget {
  const _FilaPago({
    required this.etiqueta,
    required this.valor,
    this.color = AppColors.cautiousBlue,
  });

  final String etiqueta;
  final String valor;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            etiqueta,
            style: TextStyle(
              fontSize: 13,
              color: AppColors.cautiousBlue.withValues(alpha: 0.72),
            ),
          ),
        ),
        Text(
          valor,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      ],
    );
  }
}
