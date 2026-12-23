import 'dart:convert';

import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../models/nota_proveedor.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/foto_picker.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/invoice_preview_card.dart';
import '../widgets/landscape_background.dart';

/// Flujo de una foto: nota de proveedor -> precios con margen -> guardar.
class InvoiceScannerScreen extends StatefulWidget {
  const InvoiceScannerScreen({super.key, this.api, this.inicial});

  final ApiService? api;

  /// Nota ya interpretada (por ejemplo, importada de un .malife.json).
  final NotaProveedorParse? inicial;

  static Route<void> route({ApiService? api, NotaProveedorParse? inicial}) =>
      instantRoute<void>(InvoiceScannerScreen(api: api, inicial: inicial));

  @override
  State<InvoiceScannerScreen> createState() => _InvoiceScannerScreenState();
}

class _InvoiceScannerScreenState extends State<InvoiceScannerScreen> {
  late final ApiService _api;
  late final bool _propioApi;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;

  final _multiplicador = TextEditingController(text: '1.22');
  final _proveedor = TextEditingController();
  final _textoNota = TextEditingController();

  NotaProveedorParse? _nota;
  bool _redondear = false;
  bool _cargando = false;
  bool _guardando = false;
  String? _error;
  String? _errorGuardar;

  @override
  void initState() {
    super.initState();
    _propioApi = widget.api == null;
    _api = widget.api ?? ApiService();
    final inicial = widget.inicial;
    if (inicial != null) {
      _nota = inicial;
      _redondear = inicial.redondear;
      _multiplicador.text = inicial.multiplicador.toStringAsFixed(2);
      if ((inicial.proveedor ?? '').isNotEmpty) {
        _proveedor.text = inicial.proveedor!;
      }
    }
  }

  @override
  void dispose() {
    _multiplicador.dispose();
    _proveedor.dispose();
    _textoNota.dispose();
    if (_propioApi) _api.dispose();
    super.dispose();
  }

  double get _valorMultiplicador {
    final valor = double.tryParse(
      _multiplicador.text.trim().replaceAll(',', '.'),
    );
    return valor == null || valor <= 0 ? 1.22 : valor;
  }

  Future<void> _elegirFoto() async {
    // Más resolución que una foto de animal: la nota necesita leerse.
    final dataUrl = await elegirFotoComprimida(maxLado: 1600, calidad: 0.8);
    if (dataUrl == null || !mounted) return;
    final coma = dataUrl.indexOf(',');
    final bytes = base64Decode(
      coma >= 0 ? dataUrl.substring(coma + 1) : dataUrl,
    );
    await _leer(bytes: bytes);
  }

  Future<void> _leerTexto() async {
    final texto = _textoNota.text.trim();
    if (texto.isEmpty) {
      setState(() => _error = 'Pega el texto de la nota o toma una foto.');
      return;
    }
    await _leer(texto: texto);
  }

  Future<void> _leer({List<int>? bytes, String? texto}) async {
    setState(() {
      _cargando = true;
      _error = null;
      _errorGuardar = null;
    });
    try {
      final nota = await _api.parseInvoicePhoto(bytes: bytes, text: texto);
      if (!mounted) return;
      setState(() {
        _nota = nota;
        _redondear = nota.redondear;
        _multiplicador.text = nota.multiplicador.toStringAsFixed(2);
        if ((nota.proveedor ?? '').isNotEmpty) {
          _proveedor.text = nota.proveedor!;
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
        _error = 'No se pudo leer la nota. Intenta de nuevo.';
        _cargando = false;
      });
    }
  }

  Future<void> _aplicar(List<NotaProveedorItem> items) async {
    setState(() {
      _guardando = true;
      _errorGuardar = null;
    });
    try {
      final aplicada = await _api.applyInvoiceItems(
        items,
        proveedor: _proveedor.text.trim().isEmpty
            ? null
            : _proveedor.text.trim(),
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(aplicada.mensaje)));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorGuardar = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorGuardar = 'No se pudo guardar la nota.');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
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
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(),
                const SizedBox(height: 10),
                GlassButton(
                  label: 'Tomar foto / Subir imagen',
                  icon: Icons.camera_alt_outlined,
                  filled: true,
                  tint: AppTheme.accentActual,
                  foreground: AppTheme.onAccentActual,
                  fontSize: 13.5,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  onPressed: _cargando ? null : _elegirFoto,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  key: const ValueKey('nota-texto'),
                  controller: _textoNota,
                  hint: '…o pega el texto OCR de la nota',
                  icon: Icons.text_snippet_outlined,
                  maxLines: 2,
                  minLines: 1,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _leerTexto(),
                  suffix: GlassIconButton(
                    icon: Icons.send_rounded,
                    size: 32,
                    iconSize: 16,
                    tooltip: 'Leer texto',
                    onPressed: _cargando ? null : _leerTexto,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: GlassTextField(
                        key: const ValueKey('nota-multiplicador'),
                        controller: _multiplicador,
                        hint: 'Multiplicador / margen',
                        icon: Icons.percent_rounded,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GlassTextField(
                        key: const ValueKey('nota-proveedor'),
                        controller: _proveedor,
                        hint: 'Proveedor (opcional)',
                        icon: Icons.local_shipping_outlined,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    GlassChip(
                      label: _redondear
                          ? 'Redondeo comercial .50'
                          : 'Sin redondeo',
                      icon: Icons.calculate_outlined,
                      color: _redondear
                          ? AppTheme.acentoHardware
                          : AppTheme.mint,
                      textColor: AppTheme.ivory,
                      fontSize: 9.5,
                    ),
                    const Spacer(),
                    Text(
                      'Margen ${_valorMultiplicador.toStringAsFixed(2)}x',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.mint,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(child: _buildCuerpo()),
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
            icon: Icons.document_scanner_outlined,
            size: 44,
            iconSize: 22,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Escáner de notas',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  'Foto del proveedor · margen automático',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Volver',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _buildCuerpo() {
    if (_cargando) {
      return const GlassLoading(message: 'Leyendo la nota del proveedor...');
    }
    if (_error != null && _nota == null) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo leer',
        message: _error!,
        action: SizedBox(
          width: 190,
          child: GlassButton(
            label: 'Intentar de nuevo',
            icon: Icons.refresh_rounded,
            onPressed: _leerTexto,
          ),
        ),
      );
    }
    final nota = _nota;
    if (nota == null) {
      return const GlassEmptyState(
        icon: Icons.receipt_long_outlined,
        title: 'Sin nota todavía',
        message:
            'Toma una foto de la lista del proveedor o pega su texto. '
            'Aquí verás los productos con el precio de venta sugerido.',
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 24),
      child: InvoicePreviewCard(
        key: ObjectKey(nota.items),
        items: nota.items,
        multiplier: _valorMultiplicador,
        roundSalePrice: _redondear,
        guardando: _guardando,
        error: _errorGuardar,
        onGuardar: _aplicar,
      ),
    );
  }
}
