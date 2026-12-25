import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../config/screen_theme.dart';
import '../theme/app_theme.dart';
import '../utils/barcode.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/scanner_view.dart';

/// Escáner simple para capturar un código de barras y asignarlo a un producto.
/// Devuelve el código leído (String) o null si se cancela.
class AssignBarcodeDialog extends StatefulWidget {
  const AssignBarcodeDialog({
    super.key,
    required this.productoNombre,
  });

  final String productoNombre;

  static Future<String?> show(
    BuildContext context, {
    required String productoNombre,
  }) {
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => GlassThemeScope(
        theme: ScreenTheme.dashboardFallback,
        child: AssignBarcodeDialog(productoNombre: productoNombre),
      ),
    );
  }

  @override
  State<AssignBarcodeDialog> createState() => _AssignBarcodeDialogState();
}

class _AssignBarcodeDialogState extends State<AssignBarcodeDialog> {
  late final MobileScannerController _controller;
  bool _detectado = false;
  String? _ultimo;

  @override
  void initState() {
    super.initState();
    _controller = createStoreScannerController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_detectado) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw == null || raw.isEmpty) continue;
      final limpio = cleanBarcode(raw);
      if (limpio.isEmpty) continue;
      _detectado = true;
      _ultimo = limpio;
      // Cierra automáticamente en cuanto detecta.
      Navigator.of(context).pop(limpio);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: GlassContainer(
          padding: const EdgeInsets.all(14),
          borderRadius: 24,
          blur: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.qr_code_scanner_rounded,
                      color: AppTheme.sand, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Asignar código a "${widget.productoNombre}"',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Apunta la cámara al código de barras. Se guardará automáticamente al detectarlo.',
                style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
              ),
              const SizedBox(height: 10),
              ScannerView(
                controller: _controller,
                onDetect: _onDetect,
                height: 280,
                active: !_detectado,
                lastCode: _ultimo,
              ),
              const SizedBox(height: 10),
              GlassButton(
                label: 'Cancelar',
                icon: Icons.close_rounded,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
