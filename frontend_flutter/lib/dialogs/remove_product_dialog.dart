import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Modal Crystal Glass para buscar un producto, restar unidades o eliminarlo.
class RemoveProductDialog extends StatefulWidget {
  const RemoveProductDialog({
    super.key,
    required this.api,
    this.modulo = 'retail',
  });

  final ApiService api;

  /// Inventario del módulo activo.
  final String modulo;

  static Future<String?> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: RemoveProductDialog(api: api),
      ),
    );
  }

  @override
  State<RemoveProductDialog> createState() => _RemoveProductDialogState();
}

class _RemoveProductDialogState extends State<RemoveProductDialog> {
  final _busqueda = TextEditingController();
  final _cantidad = TextEditingController(text: '1');

  List<Producto> _productos = [];
  Producto? _seleccionado;
  bool _cargando = true;
  bool _ocupado = false;
  bool _confirmandoBorrado = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _busqueda.dispose();
    _cantidad.dispose();
    super.dispose();
  }

  List<Producto> get _filtrados {
    final term = _busqueda.text.trim().toLowerCase();
    if (term.isEmpty) {
      return _productos;
    }
    return _productos.where((producto) {
      return producto.nombre.toLowerCase().contains(term) ||
          (producto.codigoBarras ?? '').toLowerCase().contains(term) ||
          producto.categoria.toLowerCase().contains(term) ||
          producto.especificacionesTexto.toLowerCase().contains(term);
    }).toList();
  }

  Future<void> _cargar() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      // Este modal filtra localmente: necesita el inventario completo.
      final productos = await widget.api.getProductos(
        limit: 500,
        modulo: widget.modulo,
      );
      if (!mounted) {
        return;
      }
      Producto? seleccionAnterior;
      if (_seleccionado != null) {
        for (final producto in productos) {
          if (producto.id == _seleccionado!.id) {
            seleccionAnterior = producto;
            break;
          }
        }
      }
      setState(() {
        _productos = productos;
        _seleccionado = seleccionAnterior;
        _cargando = false;
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.message;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = 'No se pudo cargar el inventario.';
        _cargando = false;
      });
    }
  }

  void _seleccionar(Producto producto) {
    setState(() {
      _seleccionado = producto;
      _cantidad.text = '1';
      _confirmandoBorrado = false;
      _error = null;
    });
  }

  Future<void> _quitarUnidades() async {
    final producto = _seleccionado;
    if (producto == null) {
      setState(() => _error = 'Selecciona un producto de la lista.');
      return;
    }
    final cantidad = int.tryParse(_cantidad.text.trim());
    if (cantidad == null || cantidad <= 0) {
      setState(() => _error = 'La cantidad a quitar debe ser mayor que 0.');
      return;
    }
    if (cantidad > producto.cantidad) {
      setState(() {
        _error =
            'Solo hay ${producto.cantidad} unidades de '
            '"${producto.nombre}".';
      });
      return;
    }

    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final actualizado = await widget.api.ajustarStock(producto.id, -cantidad);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(
        'Stock de "${actualizado.nombre}" actualizado a ${actualizado.cantidad}.',
      );
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'No se pudo ajustar el stock.');
    } finally {
      if (mounted) {
        setState(() => _ocupado = false);
      }
    }
  }

  Future<void> _eliminar() async {
    final producto = _seleccionado;
    if (producto == null) {
      return;
    }
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final mensaje = await widget.api.eliminarProducto(producto.id);
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(mensaje);
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = error.message);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'No se pudo eliminar el producto.');
    } finally {
      if (mounted) {
        setState(() => _ocupado = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final seleccionado = _seleccionado;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 620,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(24),
            borderRadius: 24,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const GlassIcon(
                      icon: Icons.remove_rounded,
                      size: 52,
                      iconSize: 26,
                      color: AppTheme.warning,
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Quitar producto',
                            style: TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Busca, ajusta stock o elimina del inventario',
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
                      onPressed: _ocupado
                          ? null
                          : () => Navigator.of(context).pop(null),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Divider(
                  color: AppColors.cautiousBlue.withValues(alpha: 0.12),
                  height: 1,
                ),
                const SizedBox(height: 16),
                GlassTextField(
                  controller: _busqueda,
                  hint: 'Buscar por nombre, código o categoría...',
                  icon: Icons.search_rounded,
                  onChanged: (_) => setState(() {
                    _confirmandoBorrado = false;
                  }),
                  suffix: _busqueda.text.isEmpty
                      ? null
                      : GlassIconButton(
                          icon: Icons.close_rounded,
                          size: 32,
                          iconSize: 16,
                          tooltip: 'Limpiar búsqueda',
                          onPressed: () => setState(() {
                            _busqueda.clear();
                            _confirmandoBorrado = false;
                          }),
                        ),
                ),
                const SizedBox(height: 14),
                SizedBox(height: 286, child: _buildLista()),
                if (seleccionado != null) ...[
                  const SizedBox(height: 16),
                  GlassContainer(
                    padding: const EdgeInsets.all(14),
                    borderRadius: 16,
                    showShadow: false,
                    borderColor: AppTheme.accent.withValues(alpha: 0.30),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.check_circle_outline,
                              size: 17,
                              color: AppTheme.accent,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                seleccionado.nombre,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Stock: ${seleccionado.cantidad}',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.stockColor(
                                  seleccionado.cantidad,
                                ),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            SizedBox(
                              width: 120,
                              child: GlassTextField(
                                controller: _cantidad,
                                hint: 'Cantidad',
                                icon: Icons.numbers_rounded,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                ],
                                onChanged: (_) => setState(() {
                                  _confirmandoBorrado = false;
                                  _error = null;
                                }),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: GlassButton(
                                label: 'Quitar unidades',
                                icon: Icons.remove_circle_outline,
                                loading: _ocupado,
                                onPressed: _ocupado ? null : _quitarUnidades,
                              ),
                            ),
                            const SizedBox(width: 10),
                            GlassIconButton(
                              icon: Icons.delete_outline_rounded,
                              color: AppTheme.danger,
                              tooltip: 'Eliminar producto',
                              onPressed: _ocupado || _confirmandoBorrado
                                  ? null
                                  : () => setState(() {
                                      _confirmandoBorrado = true;
                                      _error = null;
                                    }),
                            ),
                          ],
                        ),
                        if (_confirmandoBorrado) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppTheme.danger.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppTheme.danger.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  '¿Eliminar este producto definitivamente?',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Se borrará del inventario. El historial de '
                                  'movimientos se conserva.',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.cautiousBlue.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: GlassButton(
                                        label: 'Cancelar',
                                        onPressed: _ocupado
                                            ? null
                                            : () => setState(
                                                () =>
                                                    _confirmandoBorrado = false,
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: GlassButton(
                                        label: 'Sí, borrar',
                                        icon: Icons.delete_forever_rounded,
                                        tint: AppTheme.danger,
                                        loading: _ocupado,
                                        onPressed: _ocupado ? null : _eliminar,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  GlassErrorBox(message: _error!),
                ],
                const SizedBox(height: 8),
                Text(
                  'Selecciona un producto para habilitar los controles de '
                  'stock y borrado.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.cautiousBlue.withValues(alpha: 0.50),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLista() {
    if (_cargando) {
      return const GlassLoading(message: 'Cargando inventario...');
    }
    if (_error != null && _productos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Sin conexión con la API',
        message: _error!,
        action: SizedBox(
          width: 170,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargar,
          ),
        ),
      );
    }

    final productos = _filtrados;
    if (productos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.search_off_rounded,
        title: _productos.isEmpty ? 'Inventario vacío' : 'Sin resultados',
        message: _productos.isEmpty
            ? 'Agrega productos desde el panel de acciones.'
            : 'Prueba con otro nombre, código o categoría.',
      );
    }

    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: productos.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final producto = productos[index];
        final selected = _seleccionado?.id == producto.id;

        return GlassContainer(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          borderRadius: 14,
          showShadow: false,
          onTap: _ocupado ? null : () => _seleccionar(producto),
          borderColor: selected
              ? AppTheme.accent.withValues(alpha: 0.75)
              : AppColors.cautiousBlue.withValues(alpha: 0.16),
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    AppTheme.accent.withValues(alpha: 0.18),
                    AppTheme.accentBlue.withValues(alpha: 0.07),
                  ],
                )
              : null,
          child: Row(
            children: [
              GlassIcon(
                icon: Icons.inventory_2_outlined,
                size: 38,
                iconSize: 18,
                color: selected ? AppTheme.accent : AppColors.cautiousBlue,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      producto.nombre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${producto.categoria} · '
                      '${formatMoney(producto.precioVenta)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.60),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${producto.cantidad} u.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.stockColor(producto.cantidad),
                    ),
                  ),
                  if (producto.codigoBarras != null)
                    Text(
                      producto.codigoBarras!,
                      style: TextStyle(
                        fontSize: 9.5,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.45),
                      ),
                    ),
                ],
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                const GlassIcon(
                  icon: Icons.check_rounded,
                  size: 28,
                  iconSize: 16,
                  color: AppTheme.accent,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
