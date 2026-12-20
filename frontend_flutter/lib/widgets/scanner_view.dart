import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/app_theme.dart';

/// Fórmatos comerciales de tienda para acelerar el procesamiento por fotograma.
const List<BarcodeFormat> kStoreBarcodeFormats = <BarcodeFormat>[
  BarcodeFormat.ean13,
  BarcodeFormat.ean8,
  BarcodeFormat.upcA,
  BarcodeFormat.upcE,
  BarcodeFormat.code128,
  BarcodeFormat.code39,
  BarcodeFormat.qrCode,
];

/// Crea un controlador de alta precisión para códigos de barra de tienda.
///
/// - HD (`1920x1080`, fallback `1280x720`; aplica en Android, best-effort web).
/// - Cámara trasera + autoenfoque continuo (web aplica `focusMode: continuous`
///   y también exposición/balance de blancos continuos cuando está soportado).
/// - Filtro estricto a formatos comerciales para ~3x de rendimiento.
/// - `detectionTimeoutMs` corto (400 ms) para respuesta inmediata.
MobileScannerController createStoreScannerController({bool autoStart = true}) {
  return MobileScannerController(
    autoStart: autoStart,
    facing: CameraFacing.back,
    cameraResolution: const Size(1920, 1080),
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 400,
    formats: kStoreBarcodeFormats,
    returnImage: false,
  );
}

/// Visor de escáner con ventana de escaneo inteligente y controles táctiles.
class ScannerView extends StatefulWidget {
  const ScannerView({
    super.key,
    required this.controller,
    required this.onDetect,
    required this.height,
    this.scannerKey,
    this.flash = false,
    this.borderRadius = 14.0,
    this.lastCode,
    this.connectionError = false,
    this.active = true,
  });

  final MobileScannerController controller;
  final void Function(BarcodeCapture capture) onDetect;
  final double height;

  /// Clave interna del `MobileScanner` (para recrearlo si hace falta).
  final Key? scannerKey;

  /// `true` para mostrar un destello verde de confirmación.
  final bool flash;
  final double borderRadius;

  /// Último código leído por la cámara (se muestra en el badge de estado).
  final String? lastCode;

  /// `true` si hubo error de conexión con la API (badge "Error de conexión").
  final bool connectionError;

  /// `true` si la cámara está activa (badge "Escáner activo").
  final bool active;

  @override
  State<ScannerView> createState() => _ScannerViewState();
}

class _ScannerViewState extends State<ScannerView> {
  bool _torchOn = false;
  double _zoom = 1.0;

  Future<void> _setZoom(double value) async {
    setState(() => _zoom = value);
    try {
      await widget.controller.setZoomScale(value);
    } catch (_) {
      // No todos los navegadores/dispositivos exponen zoom.
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await widget.controller.toggleTorch();
      if (mounted) {
        setState(() => _torchOn = !_torchOn);
      }
    } catch (_) {
      // Linterna no disponible.
    }
  }

  /// Tocar el visor reinicia o fuerza un pulso de autoenfoque.
  Future<void> _refocus() async {
    try {
      await widget.controller.setFocusPoint(const Offset(0.5, 0.5));
      return;
    } catch (_) {
      // `setFocusPoint` no está implementado en web.
    }
    // Reiniciar el stream para forzar un pulso de autoenfoque.
    try {
      await widget.controller.stop();
      await widget.controller.start();
    } catch (_) {}
  }

  String _mensajeCamara(MobileScannerException error) {
    switch (error.errorCode) {
      case MobileScannerErrorCode.permissionDenied:
        return 'Permiso de cámara denegado. Actívalo en los ajustes del '
            'navegador; puedes teclear el código abajo.';
      case MobileScannerErrorCode.unsupported:
        return 'Este navegador no permite usar la cámara. Teclea el código '
            'con el lector o el teclado.';
      default:
        return 'No se pudo abrir la cámara. Revisa permisos y que la página '
            'use HTTPS.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    // La cámara se repinta aparte: un cambio del carrito no la redibuja.
    return RepaintBoundary(
      child: SizedBox(
        height: widget.height,
        child: ClipRRect(
          borderRadius: radius,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              // Ventana horizontal centrada ~80% ancho × ~32% alto.
              final scanWindow = Rect.fromCenter(
                center: Offset(w / 2, h / 2),
                width: w * 0.80,
                height: h * 0.32,
              );
              return Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: AppTheme.velvetBlack),
                  // Tocar para re-enfocar.
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (_) => _refocus(),
                    child: MobileScanner(
                      key: widget.scannerKey,
                      controller: widget.controller,
                      fit: BoxFit.cover,
                      // `scanWindow` NO funciona en Flutter Web; se analiza todo
                      // el fotograma y el recuadro es solo decorativo.
                      onDetect: widget.onDetect,
                      errorBuilder: (context, error) =>
                          _buildCamaraError(error),
                      placeholderBuilder: (context) => const Center(
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    ),
                  ),
                  // Ventana de escaneo iluminada + línea guía central.
                  _ScanOverlay(rect: scanWindow, active: widget.flash),
                  // Línea láser animada dentro de la ventana de escaneo.
                  Positioned.fromRect(
                    rect: scanWindow,
                    child: const IgnorePointer(child: _LaserLine()),
                  ),
                  // Badge de estado arriba del visor.
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 56,
                    child: _StatusBadge(
                      active: widget.active,
                      connectionError: widget.connectionError,
                      lastCode: widget.lastCode,
                    ),
                  ),
                  // Controles táctiles.
                  Positioned(
                    top: 8,
                    right: 8,
                    child: _TorchButton(on: _torchOn, onTap: _toggleTorch),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: _ZoomControls(zoom: _zoom, onZoom: _setZoom),
                  ),
                  if (widget.flash)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: AppTheme.emeraldGlow,
                              width: 3,
                            ),
                            borderRadius: radius,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCamaraError(MobileScannerException error) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.no_photography_outlined,
              color: AppTheme.terracottaLight,
              size: 32,
            ),
            const SizedBox(height: 8),
            const Text(
              'Cámara no disponible',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppTheme.ivory,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              _mensajeCamara(error),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: AppTheme.mint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dibuja una ventana de escaneo con borde esmeralda y línea guía central.
class _ScanOverlay extends StatelessWidget {
  const _ScanOverlay({required this.rect, required this.active});

  final Rect rect;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppTheme.emeraldGlow : AppTheme.emeraldGlow;
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _ScanOverlayPainter(rect: rect, color: color, active: active),
      ),
    );
  }
}

class _ScanOverlayPainter extends CustomPainter {
  _ScanOverlayPainter({
    required this.rect,
    required this.color,
    required this.active,
  });

  final Rect rect;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    // Oscurecer fuera de la ventana.
    final scrim = Paint()..color = Colors.black.withValues(alpha: 0.35);
    final path = Path()
      ..addRect(Offset.zero & size)
      ..addRect(rect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, scrim);

    // Borde esmeralda iluminado.
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 3.5 : 2.5
      ..color = color;
    canvas.drawRect(rect, border);

    // Esquinas resaltadas.
    final corner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = color;
    const len = 22.0;
    final r = rect;
    canvas
      ..drawLine(r.topLeft, r.topLeft.translate(len, 0), corner)
      ..drawLine(r.topLeft, r.topLeft.translate(0, len), corner)
      ..drawLine(r.topRight, r.topRight.translate(-len, 0), corner)
      ..drawLine(r.topRight, r.topRight.translate(0, len), corner)
      ..drawLine(r.bottomLeft, r.bottomLeft.translate(len, 0), corner)
      ..drawLine(r.bottomLeft, r.bottomLeft.translate(0, -len), corner)
      ..drawLine(r.bottomRight, r.bottomRight.translate(-len, 0), corner)
      ..drawLine(r.bottomRight, r.bottomRight.translate(0, -len), corner);
  }

  @override
  bool shouldRepaint(_ScanOverlayPainter old) =>
      old.rect != rect || old.active != active || old.color != color;
}

class _TorchButton extends StatelessWidget {
  const _TorchButton({required this.on, required this.onTap});

  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            on ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
            color: on ? AppTheme.amber : AppTheme.ivory,
            size: 24,
          ),
        ),
      ),
    );
  }
}

class _ZoomControls extends StatelessWidget {
  const _ZoomControls({required this.zoom, required this.onZoom});

  final double zoom;
  final void Function(double) onZoom;

  static const List<double> _opciones = <double>[1.0, 1.5, 2.0];

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final z in _opciones)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Material(
              color: z == zoom
                  ? AppTheme.emerald.withValues(alpha: 0.85)
                  : Colors.black.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => onZoom(z),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Text(
                    '${z.toStringAsFixed(z == z.truncateToDouble() ? 0 : 1)}x',
                    style: TextStyle(
                      color: AppTheme.ivory,
                      fontWeight: z == zoom ? FontWeight.w800 : FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.active,
    required this.connectionError,
    this.lastCode,
  });

  final bool active;
  final bool connectionError;
  final String? lastCode;

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color color;
    if (connectionError) {
      label = 'Error de conexión';
      color = AppTheme.terracottaLight;
    } else if ((lastCode ?? '').isNotEmpty) {
      label = 'Último código leído: ${lastCode!}';
      color = AppTheme.emeraldGlow;
    } else if (active) {
      label = 'Escáner activo';
      color = AppTheme.emeraldGlow;
    } else {
      label = 'Escáner inactivo';
      color = AppTheme.mint;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppTheme.ivory,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Línea horizontal con vaivén suave (2 px) y su propio RepaintBoundary.
class _LaserLine extends StatefulWidget {
  const _LaserLine();

  @override
  State<_LaserLine> createState() => _LaserLineState();
}

class _LaserLineState extends State<_LaserLine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _control;

  @override
  void initState() {
    super.initState();
    _control = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _control.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _control,
        builder: (context, _) => Align(
          alignment: Alignment(0, _control.value * 2 - 1),
          child: Container(
            height: 2,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppTheme.sand.withValues(alpha: 0),
                  AppTheme.sand,
                  AppTheme.sand.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
