import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../config/screen_theme.dart';
import '../models/cuenta.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import 'add_product_dialog.dart';
import 'deduction_dialog.dart';
import 'free_item_dialog.dart';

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
  });

  final ApiService api;
  final ScreenTheme theme;
  final Cuenta cuenta;

  static Future<CheckoutResult?> show(
    BuildContext context, {
    required ApiService api,
    required ScreenTheme theme,
    required Cuenta cuenta,
  }) {
    return showDialog<CheckoutResult>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: CheckoutDialog(api: api, theme: theme, cuenta: cuenta),
      ),
    );
  }

  @override
  State<CheckoutDialog> createState() => _CheckoutDialogState();
}

class _CheckoutDialogState extends State<CheckoutDialog>
    with WidgetsBindingObserver {
  late final MobileScannerController _controller;
  static const List<BarcodeFormat> _formatos = <BarcodeFormat>[
    BarcodeFormat.ean13,
    BarcodeFormat.ean8,
    BarcodeFormat.upcA,
    BarcodeFormat.upcE,
    BarcodeFormat.code128,
    BarcodeFormat.code39,
    BarcodeFormat.code93,
    BarcodeFormat.itf14,
    BarcodeFormat.qrCode,
    BarcodeFormat.dataMatrix,
  ];

  final Map<String, DateTime> _ultimaLectura = <String, DateTime>{};
  final TextEditingController _montoController = TextEditingController();

  bool _procesando = false;
  bool _cobrando = false;
  bool _ocupadoAlta = false;
  bool _cerrando = false;
  bool _inventarioCambiado = false;

  Factura? _factura;
  String? _aviso;
  String? _codigoNuevo;
  String? _error;
  _Tono _tono = _Tono.info;
  int _sesion = 0;

  Cuenta get _cuenta => widget.cuenta;

  /// Productos libres guardados en catálogo (acceso rápido).
  List<Producto> _libresGuardados = <Producto>[];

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
    _controller = MobileScannerController(
      autoStart: true,
      facing: CameraFacing.back,
      detectionSpeed: DetectionSpeed.normal,
      formats: _formatos,
    );
    _cargarLibresGuardados();
  }

  Future<void> _cargarLibresGuardados() async {
    try {
      final libres = await widget.api.getProductos(libres: true);
      if (!mounted) {
        return;
      }
      setState(() => _libresGuardados = libres);
    } catch (_) {
      // Si no hay conexión, el acceso rápido simplemente no aparece.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _montoController.dispose();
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

  String _mensajeCamara(MobileScannerException error) {
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Permiso de cámara denegado. Actívalo en los ajustes del '
            'navegador y vuelve a intentar.';
      case MobileScannerErrorCode.unsupported:
        return 'Este navegador no permite escanear con la cámara. Usa el '
            'buscador del inventario o un teléfono con Chrome/Safari.';
      default:
        return 'No se pudo abrir la cámara. Revisa los permisos y que la '
            'página use HTTPS.';
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_factura != null ||
        _cobrando ||
        _procesando ||
        _ocupadoAlta ||
        _cerrando) {
      return;
    }
    String? raw;
    for (final barcode in capture.barcodes) {
      final value = (barcode.rawValue ?? '').trim();
      if (value.isNotEmpty) {
        raw = value;
        break;
      }
    }
    if (raw == null) {
      return;
    }
    final codigo = raw.trim();
    final ahora = DateTime.now();
    final anterior = _ultimaLectura[codigo];
    if (anterior != null &&
        ahora.difference(anterior) < const Duration(milliseconds: 2200)) {
      return;
    }
    _ultimaLectura[codigo] = ahora;
    unawaited(_agregarPorCodigo(codigo));
  }

  Future<void> _agregarPorCodigo(String codigo) async {
    setState(() {
      _procesando = true;
      _error = null;
      _codigoNuevo = null;
      _aviso = 'Buscando $codigo...';
      _tono = _Tono.info;
    });

    try {
      final producto = await widget.api.buscarPorCodigo(codigo);
      if (!mounted) {
        return;
      }
      if (producto == null) {
        setState(() {
          _aviso = 'Producto no registrado: $codigo';
          _tono = _Tono.aviso;
          _codigoNuevo = codigo;
        });
        unawaited(HapticFeedback.mediumImpact());
        return;
      }

      final previas = _cuenta.cantidadDe(producto.id);
      final agregado = _cuenta.agregar(producto);
      setState(() {
        if (agregado) {
          _aviso =
              '${producto.nombre} · ${formatMoney(producto.precioVenta)}'
              '${previas == 0 ? ' agregado a la cuenta' : ' (${previas + 1} en la cuenta)'}';
          _tono = _Tono.ok;
          _codigoNuevo = null;
        } else if (producto.sinStock) {
          _aviso = '${producto.nombre} no tiene existencias.';
          _tono = _Tono.error;
        } else {
          _aviso =
              'Sin más existencias de ${producto.nombre} '
              '(stock ${producto.cantidad}).';
          _tono = _Tono.aviso;
        }
      });
      unawaited(
        agregado
            ? HapticFeedback.selectionClick()
            : HapticFeedback.mediumImpact(),
      );
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _aviso = null;
        _tono = _Tono.error;
        _error = error.esNoAutorizado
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
        _error = 'No se pudo consultar el código. Revisa tu conexión.';
      });
    } finally {
      if (mounted) {
        setState(() => _procesando = false);
      }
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
    if (!_cuenta.sumar(item)) {
      _snack(
        'Sin más existencias de ${item.producto.nombre} '
        '(stock ${item.disponible}).',
      );
      return;
    }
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

  /// Elimina el renglón completo de la cuenta.
  void _quitarRenglon(CuentaItem item) {
    setState(() {
      _error = null;
      _cuenta.quitar(item);
      _aviso = '${item.producto.nombre} eliminado de la cuenta.';
      _tono = _Tono.info;
    });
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
    if (resultado.guardarEnCatalogo) {
      await _cargarLibresGuardados();
    }
  }

  /// Agrega un producto libre guardado en catálogo.
  void _agregarLibreGuardado(Producto producto) {
    setState(() {
      _error = null;
      _cuenta.agregarLibre(
        nombre: producto.nombre,
        monto: producto.precioVenta,
      );
      _aviso = '${producto.nombre} · ${formatMoney(producto.precioVenta)}';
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
    setState(() {
      _factura = null;
      _error = null;
      _aviso = 'Cuenta nueva. Escanea el primer producto.';
      _tono = _Tono.info;
      _sesion += 1;
    });
  }

  void _reintentarCamara() {
    setState(() {
      _error = null;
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

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
              Divider(color: Colors.white.withValues(alpha: 0.12), height: 1),
              const SizedBox(height: 12),
              Expanded(
                child: _factura == null
                    ? _buildContenido()
                    : _buildExito(_factura!),
              ),
            ],
          ),
        ),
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
          color: exito ? AppTheme.success : AppTheme.accent,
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
                  color: Colors.white.withValues(alpha: 0.68),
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
              color: _cuenta.vacia ? Colors.white : AppTheme.accent,
              textColor: _cuenta.vacia ? Colors.white70 : AppTheme.accent,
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
        final altoScanner = ancho ? 320.0 : 200.0;

        final escaner = _buildEscaner(alto: altoScanner);

        if (ancho) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 320, child: escaner),
              const SizedBox(width: 14),
              Expanded(child: _buildCuenta()),
            ],
          );
        }

        // En teléfonos el contenido se desplaza para no cortar la cuenta
        // cuando el teclado o la barra del navegador reducen la altura.
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              escaner,
              const SizedBox(height: 10),
              _buildCuenta(compact: true),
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
              const GlassIcon(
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
                      style: TextStyle(fontSize: 10, color: Colors.white60),
                    ),
                  ],
                ),
              ),
              ValueListenableBuilder<MobileScannerState>(
                valueListenable: _controller,
                builder: (context, state, _) {
                  final encendida = state.torchState == TorchState.on;
                  return GlassIconButton(
                    icon: encendida
                        ? Icons.flashlight_on_rounded
                        : Icons.flashlight_off_rounded,
                    size: 34,
                    iconSize: 16,
                    color: encendida ? AppTheme.warning : Colors.white,
                    tooltip: encendida
                        ? 'Apagar linterna'
                        : 'Encender linterna',
                    onPressed:
                        state.hasCameraPermission && !_cobrando && !_ocupadoAlta
                        ? () async {
                            try {
                              await _controller.toggleTorch();
                            } catch (_) {
                              // Algunos navegadores no exponen la linterna.
                            }
                          }
                        : null,
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 9),
          SizedBox(
            height: alto,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFF03121B)),
                  MobileScanner(
                    key: ValueKey('checkout-scanner-$_sesion'),
                    controller: _controller,
                    fit: BoxFit.cover,
                    onDetect: _onDetect,
                    errorBuilder: (context, error) => _buildCamaraError(error),
                    placeholderBuilder: (context) => const Center(
                      child: CircularProgressIndicator(strokeWidth: 2.4),
                    ),
                  ),
                  IgnorePointer(
                    child: Center(
                      child: FractionallySizedBox(
                        widthFactor: 0.88,
                        heightFactor: 0.42,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppTheme.accent,
                              width: 2.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.accent.withValues(alpha: 0.32),
                                blurRadius: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_procesando)
                    const Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: EdgeInsets.all(10),
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 9),
          _buildAviso(),
        ],
      ),
    );
  }

  Widget _buildAviso() {
    final sinAviso = _aviso == null;
    final color = sinAviso ? Colors.white : _tonoColor;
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
                  _aviso ??
                      'Apunta la cámara al código de barras. Puedes escanear '
                          'varios productos seguidos.',
                  style: TextStyle(
                    fontSize: 11.8,
                    height: 1.35,
                    fontWeight: sinAviso ? FontWeight.w400 : FontWeight.w600,
                    color: sinAviso
                        ? Colors.white.withValues(alpha: 0.66)
                        : Colors.white,
                  ),
                ),
              ),
            ],
          ),
          if (_codigoNuevo != null) ...[
            const SizedBox(height: 8),
            GlassButton(
              label: 'Dar de alta este código',
              icon: Icons.add_rounded,
              loading: _ocupadoAlta,
              onPressed: _ocupadoAlta ? null : _darDeAlta,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCamaraError(MobileScannerException error) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.no_photography_outlined,
            color: AppTheme.danger,
            size: 34,
          ),
          const SizedBox(height: 8),
          const Text(
            'No se pudo abrir la cámara',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 5),
          Text(
            _mensajeCamara(error),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.8,
              height: 1.35,
              color: Colors.white.withValues(alpha: 0.80),
            ),
          ),
          const SizedBox(height: 12),
          GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            primary: true,
            onPressed: _reintentarCamara,
          ),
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
              const GlassIcon(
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
                        color: Colors.white.withValues(alpha: 0.58),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (compact)
            SizedBox(height: 210, child: _buildLista())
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
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  height: 1,
                  letterSpacing: -0.8,
                  color: AppTheme.ivory,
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
                          color: Colors.white.withValues(alpha: 0.62),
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
          const SizedBox(height: 12),
          GlassButton(
            label: _cuenta.vacia
                ? 'Cobrar'
                : 'Cobrar ${formatMoney(_cuenta.total)}',
            icon: Icons.payments_rounded,
            primary: true,
            loading: _cobrando,
            onPressed: _cuenta.vacia || _cobrando || !_montoValido
                ? null
                : _cobrar,
          ),
          const SizedBox(height: 8),
          GlassButton(
            label: 'Cerrar',
            icon: Icons.close_rounded,
            onPressed: _cobrando ? null : _cerrar,
          ),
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
          label: '+ Producto Libre / Granel',
          icon: Icons.shopping_bag_outlined,
          primary: true,
          fontSize: 16,
          padding: const EdgeInsets.symmetric(vertical: 17),
          onPressed: _cobrando ? null : _abrirProductoLibre,
        ),
        if (_libresGuardados.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'ACCESO RÁPIDO · SIN CÓDIGO',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
              color: AppTheme.mint.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final producto in _libresGuardados)
                ActionChip(
                  backgroundColor: AppTheme.velvetSurface.withValues(
                    alpha: 0.75,
                  ),
                  side: BorderSide(
                    color: AppTheme.emeraldGlow.withValues(alpha: 0.35),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  avatar: const Icon(
                    Icons.shopping_bag_outlined,
                    size: 18,
                    color: AppTheme.emeraldGlow,
                  ),
                  label: Text(
                    '${producto.nombre} · ${formatMoney(producto.precioVenta)}',
                    style: const TextStyle(color: AppTheme.ivory, fontSize: 13),
                  ),
                  onPressed: _cobrando
                      ? null
                      : () => _agregarLibreGuardado(producto),
                ),
            ],
          ),
        ],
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
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 7),
      itemBuilder: (context, index) {
        final item = items[index];
        final producto = item.producto;
        return GlassContainer(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          borderRadius: 12,
          showShadow: false,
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
                      const GlassChip(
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
              SizedBox(
                width: 34,
                child: Text(
                  '${item.cantidad}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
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
                  color: Colors.white.withValues(alpha: 0.76),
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
                  color: Colors.white.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                formatMoney(factura.total),
                style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  height: 1.05,
                  letterSpacing: -1.2,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '${factura.items.length} renglones · $unidades unidades',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.64),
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
    this.color = Colors.white,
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
              color: Colors.white.withValues(alpha: 0.72),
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
