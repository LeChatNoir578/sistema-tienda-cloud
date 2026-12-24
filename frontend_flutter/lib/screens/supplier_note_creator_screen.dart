import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../models/nota_proveedor.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/download_file.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../utils/nota_proveedor_export.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/voice_record_button.dart';

/// Creador gratuito de notas de proveedor (voz/texto) con exportación.
class SupplierNoteCreatorScreen extends StatefulWidget {
  const SupplierNoteCreatorScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route({ApiService? api}) =>
      instantRoute<void>(SupplierNoteCreatorScreen(api: api));

  @override
  State<SupplierNoteCreatorScreen> createState() =>
      _SupplierNoteCreatorScreenState();
}

class _SupplierNoteCreatorScreenState extends State<SupplierNoteCreatorScreen> {
  late final ApiService _api;
  late final bool _propioApi;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;

  final _texto = TextEditingController();
  final _proveedor = TextEditingController();
  final _cliente = TextEditingController();
  final List<_FilaCreador> _filas = <_FilaCreador>[];

  bool _interpretando = false;
  String? _error;
  String _estadoVoz = 'inactivo';

  @override
  void initState() {
    super.initState();
    _propioApi = widget.api == null;
    _api = widget.api ?? ApiService();
    _filas.add(_FilaCreador());
    _prellenarNombreProveedor();
  }

  @override
  void dispose() {
    _texto.dispose();
    _proveedor.dispose();
    _cliente.dispose();
    for (final fila in _filas) {
      fila.dispose();
    }
    if (_propioApi) _api.dispose();
    super.dispose();
  }

  double get _total =>
      _filas.fold<double>(0, (suma, fila) => suma + fila.subtotal);

  int get _renglonesValidos =>
      _filas.where((f) => f.nombre.text.trim().isNotEmpty).length;

  void _snack(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  void _agregarFila() {
    setState(() => _filas.add(_FilaCreador()));
  }

  void _quitarFila(int index) {
    final fila = _filas.removeAt(index);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => fila.dispose());
  }

  /// Prefilla el campo "Nombre del proveedor" con el nombre de la cuenta
  /// del usuario logueado; el campo sigue editable.
  Future<void> _prellenarNombreProveedor() async {
    if (_proveedor.text.trim().isNotEmpty) return;
    final local = _nombreCuentaLocal();
    if (local != null && local.trim().isNotEmpty) {
      _proveedor.text = local.trim();
      return;
    }
    if (!ApiConfig.isAuthenticated) return;
    try {
      final perfil = await _api.getPerfil();
      final desdePerfil = _nombreDesdePerfil(perfil);
      if (desdePerfil != null && desdePerfil.trim().isNotEmpty) {
        _proveedor.text = desdePerfil.trim();
      }
    } catch (_) {
      // Sin perfil (sesión caducada): el campo queda editable en blanco.
    }
  }

  /// Fuente local: username del usuario recordado o nombre de la tienda.
  static String? _nombreCuentaLocal() {
    final usuario = ApiConfig.usuarioGuardado.trim();
    if (usuario.isNotEmpty) return usuario;
    final tienda = ApiConfig.tienda?.trim() ?? '';
    if (tienda.isNotEmpty) return tienda;
    return null;
  }

  /// Extrae el nombre del perfil (`user.name` / `store.name` / `username`).
  static String? _nombreDesdePerfil(Map<String, dynamic> perfil) {
    final usuario = perfil['usuario'];
    if (usuario is Map) {
      for (final clave in const [
        'name',
        'nombre',
        'display_name',
        'username',
      ]) {
        final valor = usuario[clave];
        if (valor is String && valor.trim().isNotEmpty) {
          return valor.trim();
        }
      }
    }
    final store = perfil['store'];
    if (store is Map) {
      final valor = store['name'];
      if (valor is String && valor.trim().isNotEmpty) {
        return valor.trim();
      }
    }
    for (final clave in const ['username', 'nombre_tienda', 'display_name']) {
      final valor = perfil[clave];
      if (valor is String && valor.trim().isNotEmpty) {
        return valor.trim();
      }
    }
    return null;
  }

  Future<void> _interpretar() async {
    final texto = _texto.text.trim();
    if (texto.isEmpty) {
      setState(() => _error = 'Dicta o escribe la lista de productos.');
      return;
    }
    setState(() {
      _interpretando = true;
      _error = null;
    });
    try {
      final nota = await _api.parseSupplierNote(texto);
      if (!mounted) return;
      for (final fila in _filas) {
        fila.dispose();
      }
      _filas
        ..clear()
        ..addAll(
          nota.items.map(
            (item) => _FilaCreador(
              nombre: item.name,
              cantidad: item.quantity == item.quantity.roundToDouble()
                  ? item.quantity.toInt().toString()
                  : item.quantity.toString(),
              costo: item.unitCost.toStringAsFixed(2),
              sugerido: item.suggestedPrice?.toStringAsFixed(2) ?? '',
            ),
          ),
        );
      if (_filas.isEmpty) _filas.add(_FilaCreador());
      if (_proveedor.text.trim().isEmpty &&
          (nota.supplierName ?? '').isNotEmpty) {
        _proveedor.text = nota.supplierName!;
      }
      setState(() => _interpretando = false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _interpretando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo interpretar la lista.';
        _interpretando = false;
      });
    }
  }

  Map<String, dynamic> _notaJson({DateTime? ahora}) {
    return construirNotaProveedorJson(
      supplier: _proveedor.text,
      customer: _cliente.text,
      generatedAt: ahora,
      items: _filas
          .where((f) => f.nombre.text.trim().isNotEmpty)
          .map(
            (f) => NotaCreadorItem(
              name: f.nombre.text.trim(),
              quantity: f.cantidadValor,
              unitCost: f.costoValor,
              suggestedPrice: f.sugeridoValor,
              subtotal: f.subtotal,
            ),
          )
          .toList(),
    );
  }

  bool _validar() {
    if (_renglonesValidos == 0) {
      setState(() => _error = 'Agrega al menos un producto con nombre.');
      return false;
    }
    setState(() => _error = null);
    return true;
  }

  void _exportarJson() {
    if (!_validar()) return;
    final ahora = DateTime.now();
    final contenido = codificarNotaProveedor(_notaJson(ahora: ahora));
    descargarArchivo(
      nombreArchivoNotaProveedor(ahora, proveedor: _proveedor.text),
      contenido,
      'application/json',
    );
    _snack('Archivo MaLife generado. Compártelo por WhatsApp.');
  }

  Future<void> _exportarPdf() async {
    if (!_validar()) return;
    final ahora = DateTime.now();
    try {
      final bytes = await generarPdfNotaProveedor(_notaJson(ahora: ahora));
      descargarBytes(
        nombreArchivoNotaProveedor(
          ahora,
          pdf: true,
          proveedor: _proveedor.text,
        ),
        bytes,
        'application/pdf',
      );
      _snack('Nota en PDF generada.');
    } catch (_) {
      _snack('No se pudo generar el PDF. Intenta de nuevo.');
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
                Expanded(
                  child: ListView(
                    children: [
                      _buildCaptura(),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: GlassTextField(
                              key: const ValueKey('creador-proveedor'),
                              controller: _proveedor,
                              hint: 'Nombre del proveedor',
                              icon: Icons.local_shipping_outlined,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GlassTextField(
                              controller: _cliente,
                              hint: 'Cliente / tienda',
                              icon: Icons.storefront_outlined,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      for (var i = 0; i < _filas.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        _buildFila(i),
                      ],
                      const SizedBox(height: 8),
                      GlassButton(
                        label: '+ Agregar',
                        icon: Icons.add_rounded,
                        fontSize: 13,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        onPressed: _agregarFila,
                      ),
                      const SizedBox(height: 10),
                      _buildTotal(),
                      const SizedBox(height: 10),
                      GlassButton(
                        label: 'Descargar Nota (PDF)',
                        icon: Icons.picture_as_pdf_outlined,
                        filled: true,
                        tint: AppTheme.accentActual,
                        foreground: AppTheme.onAccentActual,
                        fontSize: 13,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        onPressed: _exportarPdf,
                      ),
                      const SizedBox(height: 8),
                      GlassButton(
                        label: 'Exportar para importar en MaLife (.json)',
                        icon: Icons.file_download_outlined,
                        fontSize: 12,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        onPressed: _exportarJson,
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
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
            icon: Icons.note_add_outlined,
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
                  'Generar Nota de Proveedor',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  'Gratis · sin tocar tu inventario',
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

  Widget _buildCaptura() {
    return GlassContainer(
      padding: const EdgeInsets.all(10),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: VoiceRecordButton(
                  api: _api,
                  label: 'Dictar productos',
                  onEstado: (estado) {
                    if (mounted) setState(() => _estadoVoz = estado);
                  },
                  onText: (texto) {
                    if (!mounted) return;
                    _texto.text = texto;
                    setState(() {});
                    _interpretar();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _estadoVoz == 'escuchando'
                    ? 'Escuchando...'
                    : _estadoVoz == 'procesando'
                    ? 'Procesando...'
                    : 'Voz o texto',
                style: const TextStyle(fontSize: 10.5, color: AppTheme.mint),
              ),
            ],
          ),
          const SizedBox(height: 8),
          GlassTextField(
            key: const ValueKey('creador-texto'),
            controller: _texto,
            hint:
                'Ej. Dos Colgate de 900g, unitario 23, sugerido 34; diez cocas de 600, unitario 13',
            icon: Icons.chat_bubble_outline_rounded,
            maxLines: 3,
            minLines: 2,
            keyboardType: TextInputType.multiline,
          ),
          const SizedBox(height: 8),
          GlassButton(
            label: 'Interpretar con IA',
            icon: Icons.auto_awesome,
            filled: true,
            tint: AppTheme.accentActual,
            foreground: AppTheme.onAccentActual,
            fontSize: 13,
            padding: const EdgeInsets.symmetric(vertical: 11),
            loading: _interpretando,
            onPressed: _interpretando ? null : _interpretar,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            GlassErrorBox(message: _error!),
          ],
        ],
      ),
    );
  }

  Widget _buildFila(int index) {
    final fila = _filas[index];
    return GlassContainer(
      padding: const EdgeInsets.all(8),
      borderRadius: 12,
      blur: 0,
      showShadow: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _CampoCreador(
                  fieldKey: ValueKey('creador-nombre-$index'),
                  controller: fila.nombre,
                  hint: 'Producto',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              IconButton(
                key: ValueKey('creador-quitar-$index'),
                tooltip: 'Quitar',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: AppTheme.roseMuted,
                ),
                onPressed: () => _quitarFila(index),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              SizedBox(
                width: 52,
                child: _CampoCreador(
                  fieldKey: ValueKey('creador-cantidad-$index'),
                  controller: fila.cantidad,
                  hint: 'Cant.',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _CampoCreador(
                  fieldKey: ValueKey('creador-costo-$index'),
                  controller: fila.costo,
                  hint: 'Costo unit.',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: _CampoCreador(
                  fieldKey: ValueKey('creador-sugerido-$index'),
                  controller: fila.sugerido,
                  hint: 'Sugerido',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 64,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    formatMoney(fila.subtotal),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.sand,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTotal() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xCC334B51),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$_renglonesValidos productos',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                'Total: ${formatMoney(_total)}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.sand,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilaCreador {
  _FilaCreador({
    String nombre = '',
    String cantidad = '1',
    String costo = '',
    String sugerido = '',
  }) : nombre = TextEditingController(text: nombre),
       cantidad = TextEditingController(text: cantidad),
       costo = TextEditingController(text: costo),
       sugerido = TextEditingController(text: sugerido);

  final TextEditingController nombre;
  final TextEditingController cantidad;
  final TextEditingController costo;
  final TextEditingController sugerido;

  double get cantidadValor =>
      double.tryParse(cantidad.text.trim().replaceAll(',', '.')) ?? 1;

  double get costoValor =>
      double.tryParse(costo.text.trim().replaceAll(',', '.')) ?? 0;

  double? get sugeridoValor {
    final texto = sugerido.text.trim().replaceAll(',', '.');
    return texto.isEmpty ? null : double.tryParse(texto);
  }

  double get subtotal => cantidadValor * costoValor;

  void dispose() {
    nombre.dispose();
    cantidad.dispose();
    costo.dispose();
    sugerido.dispose();
  }
}

class _CampoCreador extends StatelessWidget {
  const _CampoCreador({
    required this.controller,
    required this.hint,
    this.fieldKey,
    this.keyboardType,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final Key? fieldKey;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: fieldKey,
      controller: controller,
      keyboardType: keyboardType,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 11.5, color: AppTheme.ivory),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 10, color: AppTheme.mint),
        isDense: true,
        filled: true,
        fillColor: const Color(0xCC1C3D42),
        contentPadding: const EdgeInsets.symmetric(horizontal: 7, vertical: 9),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppTheme.glassBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppTheme.glassBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppTheme.sand),
        ),
      ),
    );
  }
}
