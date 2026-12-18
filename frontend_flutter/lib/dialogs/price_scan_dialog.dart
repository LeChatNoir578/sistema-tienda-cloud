import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../config/screen_theme.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import 'add_product_dialog.dart';
import 'cantidad_dialog.dart';

/// Qué hacer con el producto encontrado al cerrar el visor.
enum PriceScanAction {
  /// Enviar el producto a la cuenta de cobro.
  agregarCuenta,

  /// Solo cerrar (consulta de precio sin tocar el inventario).
  cerrar,
}

/// Resultado del visor de consulta rápida de precio.
class PriceScanResult {
  const PriceScanResult({
    required this.accion,
    this.producto,
    this.productoCreado = false,
    this.cantidad = 1,
  });

  final PriceScanAction accion;
  final Producto? producto;

  /// Unidades a agregar a la cuenta.
  final int cantidad;

  /// `true` si durante el visor se dio de alta un producto nuevo.
  final bool productoCreado;
}

enum _Estado { escaneando, buscando, encontrado, noRegistrado, error }

/// Modal Crystal Glass: escanea un código de barras y consulta su precio.
///
/// Si el producto existe muestra la tarjeta de precio y permite enviarlo a la
/// cuenta de cobro. Si no existe ofrece darlo de alta con el mismo código.
class PriceScanDialog extends StatefulWidget {
  const PriceScanDialog({
    super.key,
    required this.api,
    required this.theme,
    this.modoCobro = false,
  });

  final ApiService api;
  final ScreenTheme theme;
  final bool modoCobro;

  static Future<PriceScanResult?> show(
    BuildContext context, {
    required ApiService api,
    required ScreenTheme theme,
    bool modoCobro = false,
  }) {
    return showDialog<PriceScanResult>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: PriceScanDialog(api: api, theme: theme, modoCobro: modoCobro),
      ),
    );
  }

  @override
  State<PriceScanDialog> createState() => _PriceScanDialogState();
}

class _PriceScanDialogState extends State<PriceScanDialog>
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

  _Estado _estado = _Estado.escaneando;
  Producto? _producto;
  String? _codigo;
  String? _error;
  String? _ultimoCodigo;
  bool _productoCreado = false;
  int _cantidad = 1;
  bool _ocupado = false;
  bool _cerrando = false;
  int _scannerSession = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = MobileScannerController(
      autoStart: true,
      facing: CameraFacing.back,
      detectionSpeed: DetectionSpeed.noDuplicates,
      formats: _formatos,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        if (_estado == _Estado.escaneando && !_controller.value.isRunning) {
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
            'navegador y vuelve a abrir el escáner.';
      case MobileScannerErrorCode.unsupported:
        return 'Este navegador no permite escanear con la cámara. '
            'Escribe el código en el buscador del inventario.';
      default:
        return 'No se pudo abrir la cámara. Revisa los permisos y que la '
            'página use HTTPS.';
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_estado != _Estado.escaneando || _ocupado || _cerrando) {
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
    if (codigo == _ultimoCodigo) {
      return;
    }
    _ultimoCodigo = codigo;
    unawaited(_consultar(codigo));
  }

  Future<void> _consultar(String codigo) async {
    setState(() {
      _estado = _Estado.buscando;
      _codigo = codigo;
      _producto = null;
      _error = null;
      _cantidad = 1;
    });
    try {
      await _controller.stop();
    } catch (_) {
      // Si la cámara no estaba activa, seguimos con la consulta.
    }

    try {
      final producto = await widget.api.buscarPorCodigo(codigo);
      if (!mounted) {
        return;
      }
      setState(() {
        if (producto == null) {
          _estado = _Estado.noRegistrado;
        } else {
          _producto = producto;
          _estado = _Estado.encontrado;
        }
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _estado = _Estado.error;
        _error = error.esNoAutorizado
            ? 'Tu sesión expiró. Cierra esta ventana e inicia sesión de nuevo.'
            : error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _estado = _Estado.error;
        _error = 'No se pudo consultar el código. Revisa tu conexión.';
      });
    }
  }

  void _escanearOtro() {
    setState(() {
      _estado = _Estado.escaneando;
      _producto = null;
      _codigo = null;
      _error = null;
      _ultimoCodigo = null;
      _cantidad = 1;
      _scannerSession += 1;
    });
  }

  void _reintentarCamara() {
    setState(() {
      _estado = _Estado.escaneando;
      _scannerSession += 1;
    });
  }

  Future<void> _cerrar([PriceScanResult? result]) async {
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
      result ??
          PriceScanResult(
            accion: PriceScanAction.cerrar,
            productoCreado: _productoCreado,
          ),
    );
  }

  void _agregar() {
    final producto = _producto;
    if (producto == null || producto.sinStock) {
      return;
    }
    unawaited(
      _cerrar(
        PriceScanResult(
          accion: PriceScanAction.agregarCuenta,
          producto: producto,
          productoCreado: _productoCreado,
          cantidad: _cantidad,
        ),
      ),
    );
  }

  Future<void> _darDeAlta() async {
    final codigo = _codigo;
    if (codigo == null || _ocupado) {
      return;
    }
    setState(() => _ocupado = true);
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
      _ocupado = false;
      if (creado != null) {
        _producto = creado;
        _estado = _Estado.encontrado;
        _productoCreado = true;
        _error = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final alto = MediaQuery.sizeOf(context).height * 0.94;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 640, maxHeight: alto),
        child: GlassContainer(
          padding: const EdgeInsets.all(18),
          borderRadius: 24,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildEncabezado(),
              const SizedBox(height: 14),
              Divider(color: Colors.white.withValues(alpha: 0.12), height: 1),
              const SizedBox(height: 14),
              Flexible(child: SingleChildScrollView(child: _buildContenido())),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEncabezado() {
    return Row(
      children: [
        GlassIcon(
          icon: Icons.qr_code_scanner_rounded,
          size: 50,
          iconSize: 24,
          color: AppTheme.accentBlue,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.modoCobro ? 'Escanear para cobrar' : 'Consultar precio',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Apunta la cámara al código de barras',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ),
        GlassIconButton(
          icon: Icons.close_rounded,
          tooltip: 'Cerrar escáner',
          onPressed: _cerrando ? null : () => _cerrar(),
        ),
      ],
    );
  }

  Widget _buildContenido() {
    switch (_estado) {
      case _Estado.escaneando:
        return _buildEscaneando();
      case _Estado.buscando:
        return _buildBuscando();
      case _Estado.encontrado:
        return _buildEncontrado(_producto!);
      case _Estado.noRegistrado:
        return _buildNoRegistrado();
      case _Estado.error:
        return _buildError();
    }
  }

  Widget _buildEscaneando() {
    return ValueListenableBuilder<MobileScannerState>(
      valueListenable: _controller,
      builder: (context, state, _) {
        final error = state.error;
        if (error != null) {
          return _buildCamaraError(error);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 270,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: Color(0xFF0D0D0D)),
                    MobileScanner(
                      key: ValueKey('scanner-$_scannerSession'),
                      controller: _controller,
                      fit: BoxFit.cover,
                      onDetect: _onDetect,
                      errorBuilder: (context, error) =>
                          _buildCamaraErrorInline(error),
                      placeholderBuilder: (context) => const Center(
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    ),
                    IgnorePointer(
                      child: Center(
                        child: FractionallySizedBox(
                          widthFactor: 0.86,
                          heightFactor: 0.50,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppTheme.accent,
                                width: 2.5,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.accent.withValues(
                                    alpha: 0.35,
                                  ),
                                  blurRadius: 18,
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
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Acerca el código de barras al recuadro. Si no detecta, '
                    'mejora la luz y vuelve a intentar.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: Colors.white.withValues(alpha: 0.70),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildCamaraErrorInline(MobileScannerException error) {
    return _buildCamaraError(error);
  }

  Widget _buildCamaraError(MobileScannerException error) {
    return GlassContainer(
      padding: const EdgeInsets.all(20),
      borderRadius: 20,
      borderColor: AppTheme.danger.withValues(alpha: 0.45),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppTheme.danger.withValues(alpha: 0.16),
          AppTheme.danger.withValues(alpha: 0.04),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassIcon(
            icon: Icons.no_photography_outlined,
            size: 58,
            iconSize: 28,
            color: AppTheme.danger,
          ),
          const SizedBox(height: 12),
          const Text(
            'No se pudo abrir la cámara',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            _mensajeCamara(error),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: 'Reintentar',
                  icon: Icons.refresh_rounded,
                  primary: true,
                  onPressed: _reintentarCamara,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: 'Cerrar',
                  icon: Icons.close_rounded,
                  onPressed: () => _cerrar(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBuscando() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      borderRadius: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 34,
            height: 34,
            child: CircularProgressIndicator(strokeWidth: 2.6),
          ),
          const SizedBox(height: 16),
          Text(
            _codigo == null ? 'Consultando...' : 'Buscando $_codigo...',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            'Consultando el inventario en la nube.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEncontrado(Producto producto) {
    final stockColor = AppTheme.stockColor(producto.cantidad);
    final specs = producto.especificacionesTexto;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassContainer(
          padding: const EdgeInsets.all(18),
          borderRadius: 20,
          borderColor: stockColor.withValues(alpha: 0.45),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.deepSurface.withValues(alpha: 0.90),
              AppTheme.deepSurface.withValues(alpha: 0.70),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                producto.nombre,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  height: 1.12,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  GlassChip(
                    label: producto.categoria,
                    icon: Icons.label_outline_rounded,
                  ),
                  if (producto.codigoBarras != null)
                    GlassChip(
                      label: producto.codigoBarras!,
                      icon: Icons.qr_code_2_rounded,
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'PRECIO DE VENTA',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: Colors.white.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                formatMoney(producto.precioVenta),
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  height: 1.05,
                  letterSpacing: -1,
                ),
              ),
              const SizedBox(height: 14),
              Divider(color: Colors.white.withValues(alpha: 0.14), height: 1),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.notes_rounded,
                    size: 17,
                    color: Colors.white.withValues(alpha: 0.65),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      specs.isEmpty ? 'Sin especificaciones' : specs,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.4,
                        color: Colors.white.withValues(alpha: 0.86),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GlassChip(
                label: producto.sinStock
                    ? 'Sin existencias'
                    : '${producto.cantidad} disponibles',
                icon: producto.sinStock
                    ? Icons.remove_shopping_cart_outlined
                    : Icons.inventory_2_outlined,
                color: stockColor,
                textColor: stockColor,
                fontSize: 13,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (producto.sinStock)
          GlassButton(
            label: 'Sin existencias',
            icon: Icons.remove_shopping_cart_outlined,
            onPressed: null,
          )
        else ...[
          _buildSelectorCantidad(producto),
          const SizedBox(height: 10),
          GlassButton(
            label: 'Agregar $_cantidad a la cuenta',
            icon: Icons.add_shopping_cart_rounded,
            primary: true,
            onPressed: _agregar,
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: GlassButton(
                label: 'Escanear otro',
                icon: Icons.refresh_rounded,
                onPressed: _escanearOtro,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton(
                label: 'Cerrar',
                icon: Icons.close_rounded,
                onPressed: () => _cerrar(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Selector - [N editable] + para la vista del producto escaneado.
  Widget _buildSelectorCantidad(Producto producto) {
    return Row(
      children: [
        GlassIconButton(
          icon: Icons.remove_rounded,
          size: 46,
          iconSize: 24,
          color: AppTheme.silverMuted,
          tooltip: 'Quitar una unidad',
          onPressed: _cantidad <= 1
              ? null
              : () => setState(() => _cantidad -= 1),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                final cantidad = await CantidadDialog.show(
                  context,
                  nombre: producto.nombre,
                  precio: producto.precioVenta,
                  inicial: _cantidad,
                  max: producto.cantidad,
                  mensajeMax: 'Solo hay ${producto.cantidad} disponibles.',
                  theme: widget.theme,
                );
                if (cantidad != null && mounted) {
                  setState(() => _cantidad = cantidad);
                }
              },
              child: Container(
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xCC1C1C1E),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x33B08D57)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$_cantidad',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.edit_rounded,
                      size: 14,
                      color: AppTheme.sand,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        GlassIconButton(
          icon: Icons.add_rounded,
          size: 46,
          iconSize: 24,
          color: AppTheme.sand,
          tooltip: 'Agregar una unidad',
          onPressed: _cantidad >= producto.cantidad
              ? null
              : () => setState(() => _cantidad += 1),
        ),
      ],
    );
  }

  Widget _buildNoRegistrado() {
    return GlassContainer(
      padding: const EdgeInsets.all(20),
      borderRadius: 20,
      borderColor: AppTheme.warning.withValues(alpha: 0.45),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppTheme.warning.withValues(alpha: 0.14),
          AppTheme.warning.withValues(alpha: 0.04),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlassIcon(
            icon: Icons.qr_code_2_rounded,
            size: 60,
            iconSize: 30,
            color: AppTheme.warning,
          ),
          const SizedBox(height: 12),
          const Text(
            'Producto no registrado',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'El código ${_codigo ?? ''} no existe en el inventario.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
          const SizedBox(height: 18),
          GlassButton(
            label: 'Dar de alta con este código',
            icon: Icons.add_rounded,
            primary: true,
            loading: _ocupado,
            onPressed: _ocupado ? null : _darDeAlta,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: 'Escanear otro',
                  icon: Icons.refresh_rounded,
                  onPressed: _ocupado ? null : _escanearOtro,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: 'Cerrar',
                  icon: Icons.close_rounded,
                  onPressed: _ocupado ? null : () => _cerrar(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassErrorBox(message: _error ?? 'No se pudo consultar el código.'),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: GlassButton(
                label: 'Escanear otro',
                icon: Icons.refresh_rounded,
                onPressed: _escanearOtro,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton(
                label: 'Cerrar',
                icon: Icons.close_rounded,
                onPressed: () => _cerrar(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
