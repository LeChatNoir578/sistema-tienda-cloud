import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../services/category_service.dart';
import '../theme/app_theme.dart';
import '../utils/categorias.dart';
import '../utils/formatters.dart';
import '../widgets/category_dropdown.dart';
import 'create_category_dialog.dart';
import 'assign_barcode_dialog.dart';
import 'confirm_delete_dialog.dart';
import 'delete_category_dialog.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Resultado de editar un producto: actualizado o eliminado.
class EditProductResult {
  const EditProductResult.updated(this.producto, {this.soloCodigo = false})
      : eliminado = false;
  const EditProductResult.deleted(this.producto)
      : eliminado = true,
        soloCodigo = false;

  final Producto producto;
  final bool eliminado;

  /// `true` si solo se guardó el código escaneado (aviso específico).
  final bool soloCodigo;
}

/// Modal reutilizable de edición completa de un producto.
///
/// Se abre desde el Inventario Principal y desde la lista de últimos
/// escaneados del Alta Rápida. Guarda con `PUT /productos/{id}` y devuelve el
/// producto actualizado.
class EditProductDialog extends StatefulWidget {
  const EditProductDialog({
    super.key,
    required this.api,
    required this.producto,
  });

  final ApiService api;
  final Producto producto;

  static Future<EditProductResult?> show(
    BuildContext context, {
    required ApiService api,
    required Producto producto,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<EditProductResult>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: EditProductDialog(api: api, producto: producto),
      ),
    );
  }

  @override
  State<EditProductDialog> createState() => _EditProductDialogState();
}

class _EditProductDialogState extends State<EditProductDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nombre;
  late final TextEditingController _codigo;
  late final TextEditingController _precio;
  late final TextEditingController _especificaciones;
  late int _cantidad;
  late String _categoria;
  late String _modulo;

  bool _guardando = false;
  String? _error;

  bool get _precioPendiente => widget.producto.precioVenta <= 0;

  @override
  void initState() {
    super.initState();
    _nombre = TextEditingController(text: widget.producto.nombre);
    _codigo = TextEditingController(text: widget.producto.codigoBarras ?? '');
    _precio = TextEditingController(
      text: widget.producto.precioVenta <= 0
          ? ''
          : widget.producto.precioVenta.toStringAsFixed(2),
    );
    _especificaciones = TextEditingController(
      text: widget.producto.especificacionesEditables,
    );
    _cantidad = widget.producto.cantidad;
    final categoriaActual = widget.producto.categoria.trim();
    _categoria = categoriaActual.isEmpty ? kCategoriaGeneral : categoriaActual;
    _modulo = widget.producto.modulo ?? 'retail';
  }

  @override
  void dispose() {
    _nombre.dispose();
    _codigo.dispose();
    _precio.dispose();
    _especificaciones.dispose();
    super.dispose();
  }

  void _sumar() => setState(() => _cantidad += 1);

  void _restar() {
    if (_cantidad <= 0) {
      return;
    }
    setState(() => _cantidad -= 1);
  }

  Future<void> _escanearCodigo() async {
    final codigo = await AssignBarcodeDialog.show(
      context,
      productoNombre: _nombre.text.trim().isEmpty
          ? widget.producto.nombre
          : _nombre.text.trim(),
    );
    if (!mounted || codigo == null || codigo.trim().isEmpty) return;
    final limpio = codigo.trim();
    // Al detectar el código se guarda de inmediato en este producto: cierra
    // el escáner y actualiza la lista sin tener que pulsar Guardar.
    setState(() {
      _guardando = true;
      _error = null;
      _codigo.text = limpio;
    });
    try {
      final actualizado = await widget.api.actualizarProducto(
        widget.producto.id,
        codigoBarras: limpio,
      );
      if (!mounted) return;
      Navigator.of(
        context,
      ).pop(EditProductResult.updated(actualizado, soloCodigo: true));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'No se pudo guardar el código. Intenta de nuevo.',
      );
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _eliminar() async {
    final confirmado = await ConfirmDeleteDialog.show(
      context,
      title: '¿Eliminar ${widget.producto.nombre}?',
      message:
          'El producto se borrará del inventario. Esta acción no se puede deshacer.',
    );
    if (!mounted || !confirmado) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      await widget.api.eliminarProducto(widget.producto.id);
      if (!mounted) return;
      Navigator.of(context).pop(EditProductResult.deleted(widget.producto));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo eliminar el producto. Intenta de nuevo.');
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _guardar() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }

    final precio = parseDecimal(_precio.text) ?? 0;
    final codigo = _codigo.text.trim();
    final specs = parseEspecificaciones(_especificaciones.text);

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      final actualizado = await widget.api.actualizarProducto(
        widget.producto.id,
        nombre: _nombre.text.trim(),
        codigoBarras: codigo.isEmpty ? null : codigo,
        precioVenta: precio,
        cantidad: _cantidad,
        categoria: _categoria,
        modulo: _modulo,
        especificaciones: specs,
        limpiarEspecificaciones: specs == null,
      );
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(EditProductResult.updated(actualizado));
    } on ApiException catch (error) {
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

  /// Selector de categoría de un toque (catálogo oficial + valor actual).
  /// Módulo dueño del producto (separa los inventarios).
  Widget _buildModulo() {
    const opciones = <(String, String)>[
      ('retail', 'Tienda'),
      ('food', 'Comida'),
      ('livestock', 'Ganado'),
      ('hardware', 'Ferretería'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'MÓDULO / INVENTARIO',
          style: TextStyle(
            fontSize: 12,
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
            for (final (valor, label) in opciones)
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => setState(() => _modulo = valor),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _modulo == valor
                          ? AppTheme.accentForMode(valor)
                          : AppTheme.glassSurface.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: _modulo == valor
                            ? AppTheme.accentForMode(valor)
                            : AppTheme.glassBorder,
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: _modulo == valor
                            ? AppTheme.onAccentForMode(valor)
                            : AppTheme.ivory,
                        fontSize: 13.5,
                        fontWeight: _modulo == valor
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Mover el producto a otro módulo no borra nada.',
          style: TextStyle(fontSize: 11, color: AppTheme.mint),
        ),
      ],
    );
  }

  Future<void> _eliminarCategoriaDeLista(String nombre) async {
    final eliminada = await confirmarYEliminarCategoria(
      context,
      api: widget.api,
      nombre: nombre,
    );
    if (!mounted || !eliminada) return;
    if (_categoria.toLowerCase() == nombre.toLowerCase()) {
      setState(() => _categoria = kCategoriaGeneral);
    }
  }

  Widget _buildCategoria() {
    final detalles = CategoryService.instance.detalles.value;
    final opciones = <String>[
      ...detalles.map((item) => item.nombre),
      if (!detalles.any(
        (item) => item.nombre.toLowerCase() == _categoria.toLowerCase(),
      ))
        _categoria,
    ];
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
              theme: GlassThemeScope.maybeOf(context),
            );
            if (creada != null && mounted) {
              setState(() => _categoria = creada);
            }
            return creada;
          },
          onDelete: (option) => _eliminarCategoriaDeLista(option.value),
          options: [
            for (final categoria in opciones)
              CategoryOption(
                value: categoria,
                label: categoria,
                deletable:
                    CategoryService.instance.buscar(categoria)?.esPersonalizada ??
                    false,
              ),
          ],
          onChanged: (v) => setState(() => _categoria = v),
        ),
      ],
    );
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
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const GlassIcon(
                        icon: Icons.edit_note_rounded,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.emeraldGlow,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Editar producto',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: AppTheme.ivory,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _precioPendiente
                                  ? 'Falta capturar el precio de venta'
                                  : 'Actualiza los datos y guarda',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: _precioPendiente
                                    ? AppTheme.amber
                                    : AppTheme.mint,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        key: const ValueKey('editar-producto-eliminar'),
                        icon: Icons.delete_outline_rounded,
                        color: AppTheme.danger,
                        tooltip: 'Eliminar producto',
                        onPressed: _guardando ? null : _eliminar,
                      ),
                      const SizedBox(width: 6),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar',
                        onPressed: _guardando
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 16),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 14),
                  ],
                  GlassTextField(
                    controller: _nombre,
                    hint: 'Nombre del producto *',
                    icon: Icons.inventory_2_outlined,
                    textInputAction: TextInputAction.next,
                    autofocus: !_precioPendiente,
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return 'Escribe el nombre del producto';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: GlassTextField(
                          controller: _codigo,
                          hint: 'Código de barras',
                          icon: Icons.qr_code_2_rounded,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GlassIconButton(
                          icon: Icons.qr_code_scanner_rounded,
                          size: 48,
                          iconSize: 22,
                          color: AppTheme.amber,
                          tooltip: 'Escanear código de barras',
                          onPressed: _guardando ? null : _escanearCodigo,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  GlassTextField(
                    controller: _precio,
                    hint: 'Precio de venta (\$) *',
                    icon: Icons.attach_money_rounded,
                    autofocus: _precioPendiente,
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
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'CANTIDAD EN STOCK',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      GlassIconButton(
                        icon: Icons.remove_rounded,
                        size: 56,
                        iconSize: 28,
                        color: AppTheme.terracottaLight,
                        tooltip: 'Quitar 1 unidad',
                        onPressed: _guardando || _cantidad <= 0
                            ? null
                            : _restar,
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            '$_cantidad',
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.8,
                              color: AppTheme.ivory,
                            ),
                          ),
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.add_rounded,
                        size: 56,
                        iconSize: 28,
                        color: AppTheme.emeraldGlow,
                        tooltip: 'Agregar 1 unidad',
                        onPressed: _guardando ? null : _sumar,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  GlassTextField(
                    controller: _especificaciones,
                    hint:
                        'Especificaciones (opcional): ej. 600 ml no retornable',
                    icon: Icons.notes_rounded,
                    maxLines: 4,
                    minLines: 3,
                    keyboardType: TextInputType.multiline,
                  ),
                  const SizedBox(height: 16),
                  _buildModulo(),
                  const SizedBox(height: 16),
                  _buildCategoria(),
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
                          label: 'Guardar cambios',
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
