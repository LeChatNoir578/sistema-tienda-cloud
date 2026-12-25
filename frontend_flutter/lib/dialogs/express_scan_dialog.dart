import 'dart:async';
import '../theme/app_colors.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../config/screen_theme.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../services/category_service.dart';
import '../services/offline_queue.dart';
import '../theme/app_theme.dart';
import '../utils/barcode.dart';
import '../utils/categorias.dart';
import '../utils/formatters.dart';
import '../utils/scan_feedback.dart';
import '../widgets/category_dropdown.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/scanner_view.dart';
import 'create_category_dialog.dart';
import 'delete_category_dialog.dart';
import 'edit_product_dialog.dart';

/// Resultado de la ventana de alta rápida.
class ExpressScanResult {
  const ExpressScanResult({
    this.inventarioCambiado = false,
    this.productos = const <Producto>[],
    this.eliminados = const <String>[],
  });

  /// `true` si se creó, editó o eliminó al menos un producto.
  final bool inventarioCambiado;

  /// Productos creados/editados para actualizar el inventario en memoria.
  final List<Producto> productos;

  /// IDs de productos eliminados durante la sesión.
  final List<String> eliminados;
}

/// Alta Rápida: escáner continuo + nombre del producto.
///
/// - Código existente: suma `+1` y muestra un banner verde esmeralda.
/// - Código nuevo: pide solo el nombre y lo crea sin precio para completarlo
///   después desde el Inventario.
class ExpressScanDialog extends StatefulWidget {
  const ExpressScanDialog({super.key, required this.api, required this.theme});

  final ApiService api;
  final ScreenTheme theme;

  static Future<ExpressScanResult?> show(
    BuildContext context, {
    required ApiService api,
    required ScreenTheme theme,
  }) {
    return showDialog<ExpressScanResult>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.68),
      builder: (_) => GlassThemeScope(
        theme: theme,
        child: ExpressScanDialog(api: api, theme: theme),
      ),
    );
  }

  @override
  State<ExpressScanDialog> createState() => _ExpressScanDialogState();
}

class _ExpressScanDialogState extends State<ExpressScanDialog>
    with WidgetsBindingObserver {
  static const Duration _cooldown = Duration(milliseconds: 1500);
  static const int _maxRecientes = 10;

  late final MobileScannerController _controller;
  final TextEditingController _codigoManual = TextEditingController();
  final TextEditingController _nombre = TextEditingController();
  final TextEditingController _especificaciones = TextEditingController();
  final FocusNode _focoCodigo = FocusNode();
  final FocusNode _focoNombre = FocusNode();

  final List<Producto> _recientes = <Producto>[];
  DateTime? _ultimaLectura;
  Timer? _bannerTimer;

  bool _procesando = false;
  bool _guardando = false;
  bool _cerrando = false;
  bool _inventarioCambiado = false;

  /// Última versión conocida de cada producto tocado en esta sesión.
  final Map<String, Producto> _cambiados = <String, Producto>{};
  final Set<String> _eliminados = <String>{};
  bool _flash = false;
  bool _scannerError = false;
  int _sesion = 0;

  /// Categoría seleccionada para el producto nuevo (un toque).
  String _categoria = kCategoriaGeneral;

  /// `true` si el usuario eligió categoría manualmente (no auto-sugerir).
  bool _categoriaTocada = false;

  /// Último código leído por la cámara (badge de estado).
  String? _ultimoCodigo;

  /// Timer de seguridad: nunca bloquear el escáner más de 1.5 s.
  Timer? _safetyTimer;
  Timer? _flashTimer;

  String? _codigoNuevo;
  String? _banner;
  String? _error;

  bool get _pidiendoNombre => _codigoNuevo != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = createStoreScannerController();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bannerTimer?.cancel();
    _flashTimer?.cancel();
    _safetyTimer?.cancel();
    _codigoManual.dispose();
    _nombre.dispose();
    _especificaciones.dispose();
    _focoCodigo.dispose();
    _focoNombre.dispose();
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
        if (!_pidiendoNombre && !_controller.value.isRunning) {
          unawaited(_controller.start().catchError((Object _) {}));
        }
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _onDetect(BarcodeCapture capture) {
    if (_guardando || _cerrando || _pidiendoNombre) {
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
    if (_procesando) {
      return;
    }
    final ahora = DateTime.now();
    final anterior = _ultimaLectura;
    if (anterior != null && ahora.difference(anterior) < _cooldown) {
      return;
    }
    _ultimaLectura = ahora;

    _confirmarLectura();
    unawaited(_procesarCodigo(codigo));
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

  void _mostrarBanner(String mensaje) {
    _bannerTimer?.cancel();
    setState(() => _banner = mensaje);
    _bannerTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted) {
        setState(() => _banner = null);
      }
    });
  }

  void _registrarReciente(Producto producto) {
    _cambiados[producto.id] = producto;
    _recientes.removeWhere((item) => item.id == producto.id);
    _recientes.insert(0, producto);
    if (_recientes.length > _maxRecientes) {
      _recientes.removeLast();
    }
  }

  Future<void> _procesarCodigo(String codigo) async {
    final limpio = cleanBarcode(codigo);
    if (limpio.isEmpty || _procesando) {
      return;
    }
    _procesando = true;
    _safetyTimer?.cancel();
    _safetyTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() => _procesando = false);
      } else {
        _procesando = false;
      }
    });
    setState(() {
      _error = null;
      _scannerError = false;
    });

    try {
      final existente = await widget.api.buscarPorCodigo(limpio);
      if (!mounted) {
        return;
      }

      if (existente != null) {
        // Código ya registrado: +1 y seguir escaneando.
        final resultado = await widget.api.altaExpress(
          codigoBarras: limpio,
          nombre: existente.nombre,
        );
        if (!mounted) {
          return;
        }
        _inventarioCambiado = true;
        setState(() {
          _registrarReciente(resultado.producto);
          _codigoNuevo = null;
        });
        _mostrarBanner('+1 agregado a ${resultado.producto.nombre}');
        unawaited(HapticFeedback.selectionClick());
        return;
      }

      // Código nuevo: pedir nombre + especificaciones + categoría.
      setState(() {
        _codigoNuevo = limpio;
        _banner = null;
        _categoria = kCategoriaGeneral;
        _categoriaTocada = false;
      });
      unawaited(HapticFeedback.mediumImpact());
      await _detenerCamara();
      if (!mounted) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focoNombre.requestFocus();
        }
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      final noAutorizado = error.esNoAutorizado;
      setState(() {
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
        _scannerError = true;
        _error = 'No se pudo consultar el código.';
      });
    } finally {
      // Siempre restablecer el bloqueo (también tras 404 o error de red).
      _safetyTimer?.cancel();
      _procesando = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _detenerCamara() async {
    try {
      await _controller.stop();
    } catch (_) {
      // La cámara puede estar ya detenida.
    }
  }

  Future<void> _iniciarCamara() async {
    try {
      await _controller.start();
    } catch (_) {
      // Si el navegador no lo permite, queda el campo manual.
    }
  }

  Future<void> _guardarNombre() async {
    final codigo = _codigoNuevo;
    final nombre = _nombre.text.trim();
    if (codigo == null || nombre.isEmpty || _guardando) {
      if (nombre.isEmpty) {
        setState(() => _error = 'Escribe el nombre del producto.');
      }
      return;
    }

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      final resultado = await widget.api.altaExpress(
        codigoBarras: codigo,
        nombre: nombre,
        especificaciones: _especificaciones.text.trim(),
        categoria: _categoria,
      );
      if (!mounted) {
        return;
      }
      _inventarioCambiado = true;
      _nombre.clear();
      _especificaciones.clear();
      setState(() {
        _registrarReciente(resultado.producto);
        _codigoNuevo = null;
        _sesion += 1;
        _categoria = kCategoriaGeneral;
        _categoriaTocada = false;
      });
      _mostrarBanner(
        resultado.creado
            ? '${resultado.producto.nombre} creado · falta precio'
            : '+1 agregado a ${resultado.producto.nombre}',
      );
      unawaited(HapticFeedback.lightImpact());
      await _iniciarCamara();
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _focoCodigo.requestFocus();
          }
        });
      }
    } on ApiException catch (error) {
      // Sin conexión: se guarda la operación y se sigue escaneando.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('create_product_express', {
          'barcode': codigo,
          'name': nombre,
          if (_especificaciones.text.trim().isNotEmpty)
            'specifications': _especificaciones.text.trim(),
          'category': _categoria,
        });
        if (!mounted) {
          return;
        }
        _inventarioCambiado = true;
        _nombre.clear();
        _especificaciones.clear();
        setState(() {
          _codigoNuevo = null;
          _sesion += 1;
          _categoria = kCategoriaGeneral;
          _categoriaTocada = false;
        });
        _mostrarBanner('Sin conexión: guardado para subir al reconectar');
        await _iniciarCamara();
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _scannerError = true;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _scannerError = true;
        _error = 'No se pudo crear el producto.';
      });
    } finally {
      _guardando = false;
      if (mounted) {
        setState(() {});
      }
    }
  }

  Future<void> _cancelarNombre() async {
    _nombre.clear();
    _especificaciones.clear();
    setState(() {
      _codigoNuevo = null;
      _error = null;
      _sesion += 1;
      _categoria = kCategoriaGeneral;
      _categoriaTocada = false;
    });
    await _iniciarCamara();
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focoCodigo.requestFocus();
        }
      });
    }
  }

  Future<void> _editar(Producto producto) async {
    await _detenerCamara();
    if (!mounted) {
      return;
    }
    final resultado = await EditProductDialog.show(
      context,
      api: widget.api,
      producto: producto,
      theme: widget.theme,
    );
    if (!mounted) {
      return;
    }
    if (resultado != null) {
      _inventarioCambiado = true;
      if (resultado.eliminado) {
        _eliminados.add(resultado.producto.id);
        _cambiados.remove(resultado.producto.id);
        setState(() {
          _recientes.removeWhere(
            (item) => item.id == resultado.producto.id,
          );
        });
      } else {
        final actualizado = resultado.producto;
        _eliminados.remove(actualizado.id);
        _cambiados[actualizado.id] = actualizado;
        setState(() {
          final index = _recientes.indexWhere(
            (item) => item.id == actualizado.id,
          );
          if (index >= 0) {
            _recientes[index] = actualizado;
          } else {
            _recientes.insert(0, actualizado);
          }
        });
      }
    }
    if (!_pidiendoNombre) {
      await _iniciarCamara();
    }
  }

  Future<void> _cerrar() async {
    if (_cerrando) {
      return;
    }
    _cerrando = true;
    await _detenerCamara();
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(
      ExpressScanResult(
        inventarioCambiado: _inventarioCambiado,
        productos: _cambiados.values.toList(),
        eliminados: _eliminados.toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final alto = MediaQuery.sizeOf(context).height * 0.94;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 720, maxHeight: alto),
        child: GlassContainer(
          padding: const EdgeInsets.all(18),
          borderRadius: 24,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildEncabezado(),
              const SizedBox(height: 12),
              Divider(color: AppTheme.glassBorder, height: 1),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_pidiendoNombre)
                        _buildNombreNuevo()
                      else ...[
                        _buildCamara(),
                        const SizedBox(height: 12),
                        _buildCodigoManual(),
                      ],
                      if (_banner != null) ...[
                        const SizedBox(height: 12),
                        _buildBanner(),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        GlassErrorBox(message: _error!),
                      ],
                      const SizedBox(height: 14),
                      _buildRecientes(),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              GlassButton(
                label: 'Cerrar alta rápida',
                icon: Icons.close_rounded,
                onPressed: _guardando ? null : _cerrar,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEncabezado() {
    return Row(
      children: [
        const GlassIcon(
          icon: Icons.bolt_rounded,
          size: 50,
          iconSize: 25,
          color: AppTheme.emeraldGlow,
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Alta Rápida (Escáner)',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: AppTheme.ivory,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'Código existente: +1 · Código nuevo: solo el nombre',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: AppTheme.mint),
              ),
            ],
          ),
        ),
        GlassIconButton(
          icon: Icons.close_rounded,
          tooltip: 'Cerrar',
          onPressed: _guardando ? null : _cerrar,
        ),
      ],
    );
  }

  Widget _buildCamara() {
    return ScannerView(
      controller: _controller,
      height: 220,
      scannerKey: ValueKey('express-scanner-$_sesion'),
      flash: _flash,
      active: !_pidiendoNombre && !_guardando && !_procesando,
      connectionError: _scannerError,
      lastCode: _ultimoCodigo,
      onDetect: _onDetect,
    );
  }

  Widget _buildCodigoManual() {
    return GlassTextField(
      controller: _codigoManual,
      focusNode: _focoCodigo,
      hint: 'Escanea o escribe el código y pulsa Enter',
      icon: Icons.qr_code_2_rounded,
      autofocus: true,
      textInputAction: TextInputAction.done,
      enabled: !_procesando,
      onSubmitted: (value) {
        final codigo = cleanBarcode(value);
        _codigoManual.clear();
        if (codigo.isEmpty) {
          return;
        }
        _ultimaLectura = DateTime.now();
        unawaited(_procesarCodigo(codigo));
      },
      suffix: GlassIconButton(
        icon: Icons.arrow_forward_rounded,
        size: 36,
        iconSize: 18,
        color: AppTheme.emeraldGlow,
        tooltip: 'Procesar código',
        onPressed: _procesando
            ? null
            : () {
                final codigo = _codigoManual.text.trim();
                _codigoManual.clear();
                if (codigo.isEmpty) {
                  return;
                }
                _ultimaLectura = DateTime.now();
                unawaited(_procesarCodigo(codigo));
              },
      ),
    );
  }

  Widget _buildNombreNuevo() {
    return GlassContainer(
      padding: const EdgeInsets.all(18),
      borderRadius: 20,
      showShadow: false,
      borderColor: AppTheme.emeraldGlow.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const GlassIcon(
                icon: Icons.new_label_outlined,
                size: 40,
                iconSize: 20,
                color: AppTheme.amber,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Código nuevo',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _codigoNuevo ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.mint,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _nombre,
            focusNode: _focoNombre,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            onChanged: _onNombreChanged,
            onFieldSubmitted: (_) => _guardarNombre(),
            style: const TextStyle(
              color: AppTheme.ivory,
              fontSize: 24,
              fontWeight: FontWeight.w800,
            ),
            cursorColor: AppTheme.emeraldGlow,
            decoration: InputDecoration(
              hintText: 'Nombre del producto...',
              hintStyle: TextStyle(
                color: AppTheme.mint.withValues(alpha: 0.45),
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
              filled: true,
              fillColor: AppTheme.velvetSurface.withValues(alpha: 0.80),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 20,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: AppTheme.glassBorder),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: AppTheme.glassBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: AppTheme.emeraldGlow.withValues(alpha: 0.9),
                  width: 1.8,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          GlassTextField(
            controller: _especificaciones,
            hint: 'Especificaciones (opcional): ej. 600 ml no retornable',
            icon: Icons.notes_rounded,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _guardarNombre(),
          ),
          const SizedBox(height: 16),
          _buildCategoriaChips(),
          const SizedBox(height: 18),
          GlassButton(
            label: 'Guardar y Seguir Escaneando',
            icon: Icons.rocket_launch_rounded,
            primary: true,
            fontSize: 16,
            padding: const EdgeInsets.symmetric(vertical: 17),
            loading: _guardando,
            onPressed: _guardando ? null : _guardarNombre,
          ),
          const SizedBox(height: 8),
          GlassButton(
            label: 'Cancelar',
            icon: Icons.close_rounded,
            onPressed: _guardando ? null : _cancelarNombre,
          ),
        ],
      ),
    );
  }

  Widget _buildBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.emerald, AppTheme.emeraldGlow],
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            color: AppColors.cautiousBlue,
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _banner ?? '',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.cautiousBlue,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Auto-sugiere categoría según el nombre si el usuario no eligió ninguna.
  void _onNombreChanged(String valor) {
    if (_categoriaTocada) {
      return;
    }
    setState(() => _categoria = sugerirCategoria(valor));
  }

  /// Catálogo dinámico + la categoría elegida si aún no está en la lista.
  List<String> get _categoriasDisponibles {
    final lista = [...CategoryService.instance.categorias.value];
    if (!lista.contains(_categoria)) {
      lista.add(_categoria);
    }
    return lista;
  }

  /// Selector de categoría de un toque con el catálogo oficial.
  Widget _buildCategoriaChips() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'CATEGORÍA',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppTheme.mint.withValues(alpha: 0.85),
          ),
        ),
        const SizedBox(height: 8),
        CategoryDropdown(
          value: _categoria,
          icon: Icons.label_outline_rounded,
          hint: kCategoriaGeneral,
          onCreate: () async {
            final creada = await CreateCategoryDialog.show(
              context,
              api: widget.api,
              theme: widget.theme,
            );
            if (creada != null && mounted) {
              setState(() {
                _categoria = creada;
                _categoriaTocada = true;
              });
            }
            return creada;
          },
          onDelete: (option) async {
            final eliminada = await confirmarYEliminarCategoria(
              context,
              api: widget.api,
              nombre: option.value,
            );
            if (!mounted || !eliminada) return;
            if (_categoria.toLowerCase() == option.value.toLowerCase()) {
              setState(() {
                _categoria = kCategoriaGeneral;
                _categoriaTocada = true;
              });
            }
          },
          options: [
            for (final categoria in _categoriasDisponibles)
              CategoryOption(
                value: categoria,
                label: categoria,
                deletable:
                    CategoryService.instance
                        .buscar(categoria)
                        ?.esPersonalizada ??
                    false,
              ),
          ],
          onChanged: (v) => setState(() {
            _categoria = v;
            _categoriaTocada = true;
          }),
        ),
      ],
    );
  }

  Widget _buildRecientes() {
    if (_recientes.isEmpty) {
      return GlassContainer(
        padding: const EdgeInsets.all(16),
        borderRadius: 16,
        showShadow: false,
        child: const Row(
          children: [
            Icon(Icons.qr_code_scanner_rounded, color: AppTheme.mint, size: 20),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Escanea un código para comenzar. Aquí verás los últimos 10 '
                'productos agregados.',
                style: TextStyle(fontSize: 12.5, color: AppTheme.mint),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'ÚLTIMOS ESCANEADOS (${_recientes.length})',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppTheme.mint.withValues(alpha: 0.85),
          ),
        ),
        const SizedBox(height: 8),
        ListView.separated(
          shrinkWrap: true,
          addAutomaticKeepAlives: false,
          scrollCacheExtent: ScrollCacheExtent.pixels(250),
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _recientes.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final producto = _recientes[index];
            return GlassContainer(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              borderRadius: 14,
              showShadow: false,
              // Fila repetida de la lista: sin BackdropFilter.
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
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            // Badge de categoría.
                            GlassChip(
                              label: producto.categoria.isEmpty
                                  ? kCategoriaGeneral
                                  : producto.categoria,
                              icon: Icons.label_outline_rounded,
                              color: AppTheme.emeraldGlow,
                              textColor: AppTheme.emeraldGlow,
                              fontSize: 10.5,
                            ),
                            Text(
                              producto.codigoBarras ?? 'Sin código',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.mint,
                              ),
                            ),
                            Text(
                              '${producto.cantidad} u.',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.mint,
                              ),
                            ),
                            if (producto.faltaPrecio)
                              const GlassChip(
                                label: 'Falta precio',
                                icon: Icons.warning_amber_rounded,
                                color: AppTheme.amber,
                                textColor: AppTheme.amber,
                                fontSize: 11.5,
                              )
                            else
                              Text(
                                formatMoney(producto.precioVenta),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.ivory,
                                ),
                              ),
                          ],
                        ),
                        if (producto.especificacionesTexto.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            producto.especificacionesTexto,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.mint,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  GlassButton(
                    label: 'Editar',
                    icon: Icons.edit_rounded,
                    expanded: false,
                    fontSize: 13.5,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    onPressed: _guardando ? null : () => _editar(producto),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
