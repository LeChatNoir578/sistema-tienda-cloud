import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../services/category_service.dart';
import '../utils/categorias.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../services/offline_queue.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/voice_order_parser.dart';
import '../widgets/category_dropdown.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/voice_record_button.dart';
import 'delete_category_dialog.dart';
import 'create_category_dialog.dart';

/// Modal Crystal Glass para registrar un producto nuevo.
class AddProductDialog extends StatefulWidget {
  const AddProductDialog({
    super.key,
    required this.api,
    this.initialCodigo,
    this.initialNombre,
  });

  final ApiService api;

  /// Nombre precargado (ej. dictado de voz).
  final String? initialNombre;

  /// Código de barras detectado por el escáner que se prellena en el formulario.
  final String? initialCodigo;

  /// Devuelve el producto creado o `null` si se canceló.
  static Future<Producto?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
    String? initialCodigo,
    String? initialNombre,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<Producto>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: AddProductDialog(
          api: api,
          initialCodigo: initialCodigo,
          initialNombre: initialNombre,
        ),
      ),
    );
  }

  @override
  State<AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<AddProductDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  late final TextEditingController _codigo;
  String _categoria = kCategoriaGeneral;
  final _cantidad = TextEditingController(text: '1');
  final _precio = TextEditingController();
  final _especificaciones = TextEditingController();

  bool _guardando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _codigo = TextEditingController(text: widget.initialCodigo ?? '');
    if ((widget.initialNombre ?? '').isNotEmpty) {
      _nombre.text = widget.initialNombre!;
    }
  }

  @override
  void dispose() {
    _nombre.dispose();
    _codigo.dispose();
    _cantidad.dispose();
    _precio.dispose();
    _especificaciones.dispose();
    super.dispose();
  }

  /// Catálogo dinámico + la categoría elegida si aún no está en la lista.
  List<String> get _categoriasDisponibles {
    final lista = [...CategoryService.instance.categorias.value];
    if (!lista.contains(_categoria)) {
      lista.add(_categoria);
    }
    return lista;
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final cantidad = int.tryParse(_cantidad.text.trim());
    final precio = parseDecimal(_precio.text);
    if (cantidad == null || cantidad < 0) {
      setState(
        () => _error = 'La cantidad debe ser un entero mayor o igual a 0.',
      );
      return;
    }
    if (precio == null || precio < 0) {
      setState(
        () => _error = 'El precio debe ser un número mayor o igual a 0.',
      );
      return;
    }

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      final creado = await widget.api.crearProducto(
        ProductoInput(
          nombre: _nombre.text.trim(),
          codigoBarras: _codigo.text.trim().isEmpty
              ? null
              : _codigo.text.trim(),
          cantidad: cantidad,
          precioVenta: precio,
          categoria: _categoria.trim().isEmpty
              ? kCategoriaGeneral
              : _categoria.trim(),
          especificaciones: parseEspecificaciones(_especificaciones.text),
        ),
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(creado);
    } on ApiException catch (error) {
      // Sin conexión o servidor dormido: se guarda para subir al reconectar.
      if (error.statusCode == 408 || error.statusCode == 503) {
        await OfflineQueue.instance.enqueue('create_product', {
          'nombre': _nombre.text.trim(),
          'codigo_barras': _codigo.text.trim().isEmpty
              ? null
              : _codigo.text.trim(),
          'cantidad': cantidad,
          'precio_venta': precio,
          'categoria': _categoria.trim().isEmpty
              ? kCategoriaGeneral
              : _categoria.trim(),
          'especificaciones': parseEspecificaciones(_especificaciones.text),
        });
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sin conexión: guardado. Se enviará al reconectar.'),
          ),
        );
        Navigator.of(context).pop();
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(
        () => _error = 'No se pudo guardar el producto. Intenta de nuevo.',
      );
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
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
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const GlassIcon(
                        icon: Icons.add_rounded,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Agregar producto',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Registra una entrada al inventario',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.calmingSpace,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: _guardando
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Divider(
                    color: AppColors.cautiousBlue.withValues(alpha: 0.12),
                    height: 1,
                  ),
                  const SizedBox(height: 18),
                  GlassTextField(
                    controller: _nombre,
                    hint: 'Nombre del producto *',
                    icon: Icons.inventory_2_outlined,
                    textInputAction: TextInputAction.next,
                    autofocus: true,
                    suffix: VoiceRecordButton(
                      api: widget.api,
                      compact: true,
                      // Dicta y llena nombre, precio, cantidad, código y
                      // categoría con lo que se escuche.
                      onText: (texto) async {
                        if (texto.trim().isEmpty) return;
                        final categorias =
                            CategoryService.instance.categorias.value;

                        // 1) Interpretación con IA en el backend (Groq).
                        Map<String, dynamic>? datos;
                        try {
                          datos = await widget.api.parseProductoVoz(
                            texto,
                            categorias: categorias,
                          );
                        } catch (_) {
                          datos = null;
                        }
                        if (!mounted) return;

                        if (datos != null) {
                          final nombre = (datos['name'] ?? '')
                              .toString()
                              .trim();
                          final categoria = (datos['category'] ?? '')
                              .toString()
                              .trim();
                          final precio =
                              (datos['price'] as num?)?.toDouble() ?? 0;
                          final cantidad =
                              (datos['quantity'] as num?)?.toInt() ?? 0;
                          final specs = (datos['specifications'] ?? '')
                              .toString()
                              .trim();
                          if (nombre.isNotEmpty) _nombre.text = nombre;
                          if (categoria.isNotEmpty) _categoria = categoria;
                          if (precio > 0) {
                            _precio.text = precio.toStringAsFixed(2);
                          }
                          if (cantidad > 0) {
                            _cantidad.text = '$cantidad';
                          }
                          if (specs.isNotEmpty) {
                            _especificaciones.text = specs;
                          }
                        } else {
                          // 2) Respaldo local (sin internet).
                          final local = parseProductDictation(
                            texto,
                            categorias: categorias,
                          );
                          if ((local.nombre ?? '').isNotEmpty) {
                            _nombre.text = local.nombre!;
                          }
                          if (local.precio != null) {
                            _precio.text = local.precio!.toStringAsFixed(2);
                          }
                          if (local.cantidad != null) {
                            _cantidad.text = '${local.cantidad}';
                          }
                          if (local.codigoBarras != null) {
                            _codigo.text = local.codigoBarras!;
                          }
                          if (local.categoria != null) {
                            _categoria = local.categoria!;
                          }
                        }

                        _nombre.selection = TextSelection.collapsed(
                          offset: _nombre.text.length,
                        );
                        setState(() {});
                      },
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Escribe el nombre del producto';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _codigo,
                    hint: 'Código de barras (opcional)',
                    icon: Icons.qr_code_2_rounded,
                    textInputAction: TextInputAction.next,
                  ),
                  if (widget.initialCodigo != null) ...[
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        const Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 15,
                          color: AppTheme.accentBlue,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Código escaneado: ${widget.initialCodigo}. '
                            'Completa nombre, precio y existencias.',
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.35,
                              color: AppColors.cautiousBlue.withValues(
                                alpha: 0.70,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  CategoryDropdown(
                    value: _categoria,
                    icon: Icons.category_outlined,
                    hint: kCategoriaGeneral,
                    onCreate: () async {
                      final creada = await CreateCategoryDialog.show(
                        context,
                        api: widget.api,
                        theme: GlassThemeScope.maybeOf(context),
                      );
                      if (creada != null && mounted) {
                        setState(() => _categoria = creada);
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
                      if (_categoria.toLowerCase() ==
                          option.value.toLowerCase()) {
                        setState(() => _categoria = kCategoriaGeneral);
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
                    onChanged: (v) => setState(() => _categoria = v),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 400;
                      final cantidadField = GlassTextField(
                        controller: _cantidad,
                        hint: 'Cantidad *',
                        icon: Icons.numbers_rounded,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        validator: (value) {
                          final parsed = int.tryParse((value ?? '').trim());
                          if (parsed == null || parsed < 0) {
                            return 'Cantidad inválida';
                          }
                          return null;
                        },
                      );
                      final precioField = GlassTextField(
                        controller: _precio,
                        hint: 'Precio de venta *',
                        icon: Icons.attach_money_rounded,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        textInputAction: TextInputAction.next,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                        ],
                        validator: (value) {
                          final parsed = parseDecimal(value ?? '');
                          if (parsed == null || parsed < 0) {
                            return 'Precio inválido';
                          }
                          return null;
                        },
                      );

                      if (compact) {
                        return Column(
                          children: [
                            cantidadField,
                            const SizedBox(height: 12),
                            precioField,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: cantidadField),
                          const SizedBox(width: 12),
                          Expanded(child: precioField),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _especificaciones,
                    hint:
                        'Especificaciones: una por línea con "Clave: Valor" '
                        '(ej. Color: Azul)',
                    icon: Icons.notes_rounded,
                    maxLines: 4,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Si escribes "Clave: Valor" en cada línea se guardan como '
                    'mapa; de lo contrario se guarda como texto libre.',
                    style: TextStyle(
                      color: AppColors.cautiousBlue.withValues(alpha: 0.55),
                      fontSize: 11.5,
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    GlassErrorBox(message: _error!),
                  ],
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: GlassButton(
                          label: 'Cancelar',
                          onPressed: _guardando
                              ? null
                              : () => Navigator.of(context).pop(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: GlassButton(
                          label: 'Guardar',
                          icon: Icons.save_outlined,
                          primary: true,
                          loading: _guardando,
                          onPressed: _guardando ? null : _guardar,
                        ),
                      ),
                    ],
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
