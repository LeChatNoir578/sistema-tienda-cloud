import 'package:flutter/material.dart';

/// Escucha una pistola escáner láser (USB-C / Bluetooth HID).
///
/// Las pistolas escriben el código como un teclado y terminan con ``Enter``.
/// Se usa un campo oculto siempre enfocado: no abre el teclado nativo en el
/// celular y no añade ninguna capa pesada de UI.
class HidScannerListener extends StatefulWidget {
  const HidScannerListener({
    super.key,
    required this.child,
    required this.onScanned,
    this.enabled = true,
  });

  final Widget child;

  /// Recibe el código completo (sin Enter).
  final ValueChanged<String> onScanned;
  final bool enabled;

  @override
  State<HidScannerListener> createState() => _HidScannerListenerState();
}

class _HidScannerListenerState extends State<HidScannerListener> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode(debugLabel: 'hid-scanner');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _enfocar());
  }

  @override
  void didUpdateWidget(HidScannerListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _enfocar());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _enfocar() {
    if (mounted && widget.enabled && !_focus.hasFocus) {
      _focus.requestFocus();
    }
  }

  void _onSubmitted(String valor) {
    final codigo = valor.trim();
    _controller.clear();
    if (!widget.enabled || codigo.isEmpty) {
      return;
    }
    widget.onScanned(codigo);
    // Deja listo el campo para el siguiente escaneo.
    _enfocar();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 0,
          top: 0,
          width: 1,
          height: 1,
          child: Opacity(
            opacity: 0.01,
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              autofocus: true,
              showCursor: false,
              enableInteractiveSelection: false,
              // Sin teclado nativo en el celular; acepta teclado físico/HID.
              keyboardType: TextInputType.none,
              textInputAction: TextInputAction.done,
              onSubmitted: _onSubmitted,
              decoration: const InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
