import 'dart:async';

import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../config/api_config.dart';
import '../models/cuenta.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../services/productos_cache.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import 'cantidad_dialog.dart';
import '../widgets/landscape_background.dart';

/// Búsqueda rápida dentro del Cobro: escribe el nombre, código o
/// especificación y agrega al carrito con cantidad ajustable.
///
/// Convive con el escáner: ambos alimentan la misma [Cuenta].
class SearchAddPanel extends StatefulWidget {
  const SearchAddPanel({
    super.key,
    required this.api,
    required this.cuenta,
    required this.onCuentaCambiada,
    this.modulo,
  });

  final ApiService api;
  final Cuenta cuenta;

  /// Inventario del módulo activo (retail, hardware...).
  final String? modulo;

  /// Se llama al agregar unidades para que el diálogo padre refresque total.
  final VoidCallback onCuentaCambiada;

  @override
  State<SearchAddPanel> createState() => _SearchAddPanelState();
}

class _SearchAddPanelState extends State<SearchAddPanel> {
  final TextEditingController _busqueda = TextEditingController();
  final Map<String, int> _cantidad = <String, int>{};
  Timer? _debounce;
  List<Producto> _resultados = <Producto>[];
  bool _cargando = false;
  bool _buscando = false;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _buscar('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _busqueda.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        _buscar(value);
      }
    });
  }

  Future<void> _buscar(String termino) async {
    final requestId = ++_requestId;
    final term = termino.trim();

    // Búsqueda instantánea sobre el catálogo cacheado (sin viaje de red).
    final cache = await ProductosCache.leer(
      storeId: ApiConfig.storeId ?? 'anon',
      businessMode: ApiConfig.effectiveBusinessMode,
      modulo: widget.modulo ?? 'retail',
    );
    if (!mounted || requestId != _requestId) return;
    if (cache != null && cache.isNotEmpty) {
      const ilimitado = 20;
      final terminoMin = term.toLowerCase();
      final filtrados = cache
          .where(
            (producto) =>
                terminoMin.isEmpty ||
                producto.nombre.toLowerCase().contains(terminoMin) ||
                (producto.barcode ?? '').toLowerCase().contains(terminoMin) ||
                producto.categoria.toLowerCase().contains(terminoMin) ||
                producto.especificacionesTexto.toLowerCase().contains(
                  terminoMin,
                ),
          )
          .take(ilimitado)
          .toList();
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _resultados = filtrados;
        _cargando = false;
        _buscando = false;
        _error = null;
        for (final producto in _resultados) {
          _cantidad.putIfAbsent(producto.id, () => 1);
        }
      });
      return;
    }

    setState(() {
      if (_resultados.isEmpty) {
        _cargando = true;
      } else {
        _buscando = true;
      }
      _error = null;
    });
    try {
      final productos = await widget.api.getProductos(
        q: term,
        modulo: widget.modulo,
      );
      if (!mounted || requestId != _requestId) {
        return;
      }
      setState(() {
        _resultados = productos.take(20).toList();
        _cargando = false;
        _buscando = false;
        for (final producto in _resultados) {
          _cantidad.putIfAbsent(producto.id, () => 1);
        }
      });
    } on ApiException catch (error) {
      if (!mounted || requestId != _requestId) {
        return;
      }
      setState(() {
        _error = error.message;
        _cargando = false;
        _buscando = false;
      });
    } catch (_) {
      if (!mounted || requestId != _requestId) {
        return;
      }
      setState(() {
        _error = 'No se pudo buscar en el inventario.';
        _cargando = false;
        _buscando = false;
      });
    }
  }

  int _cantidadDe(Producto producto) {
    final valor = _cantidad[producto.id] ?? 1;
    if (valor < 1) return 1;
    if (producto.cantidad > 0 && valor > producto.cantidad) {
      return producto.cantidad;
    }
    return valor;
  }

  void _ajustarCantidad(Producto producto, int delta) {
    final actual = _cantidadDe(producto);
    final nuevo = actual + delta;
    if (nuevo < 1) {
      return;
    }
    if (producto.cantidad > 0 && nuevo > producto.cantidad) {
      return;
    }
    setState(() => _cantidad[producto.id] = nuevo);
  }

  /// Abre el diálogo numérico y agrega de inmediato esa cantidad.
  Future<void> _abrirCantidad(Producto producto) async {
    if (producto.faltaPrecio) {
      _snack('${producto.nombre} no tiene precio. Edítalo en el inventario.');
      return;
    }
    final cantidad = await CantidadDialog.show(
      context,
      nombre: producto.nombre,
      precio: producto.precioVenta,
      inicial: _cantidadDe(producto),
      // Sin tope de stock por ahora.
    );
    if (!mounted || cantidad == null) {
      return;
    }
    final ok = widget.cuenta.agregar(
      producto,
      cantidad: cantidad,
      metodo: 'search',
    );
    if (!ok) {
      _snack(
        'Sin más existencias de ${producto.nombre} '
        '(stock ${producto.cantidad}).',
      );
      return;
    }
    setState(() => _cantidad[producto.id] = 1);
    widget.onCuentaCambiada();
    unawaited(HapticFeedback.selectionClick());
    _snack(
      'Se agregaron $cantidad × ${producto.nombre} '
      '(${formatMoney(cantidad * producto.precioVenta)})',
    );
  }

  void _agregar(Producto producto) {
    final cantidad = _cantidadDe(producto);
    if (producto.faltaPrecio) {
      _snack('${producto.nombre} no tiene precio. Edítalo en el inventario.');
      return;
    }
    final ok = widget.cuenta.agregar(
      producto,
      cantidad: cantidad,
      metodo: 'search',
    );
    if (!ok) {
      _snack(
        'Sin más existencias de ${producto.nombre} '
        '(stock ${producto.cantidad}).',
      );
      return;
    }
    setState(() => _cantidad[producto.id] = 1);
    widget.onCuentaCambiada();
    unawaited(HapticFeedback.selectionClick());
    _snack(
      '${producto.nombre} ×$cantidad agregado · '
      '${formatMoney(widget.cuenta.total)} en la cuenta.',
    );
  }

  void _snack(String mensaje) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(AppSettings.traducirLibre(mensaje))),
      );
  }

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(12),
      borderRadius: 18,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GlassIcon(
                icon: Icons.manage_search_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.sand,
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Buscar y agregar',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    Text(
                      'Nombre, código o especificación',
                      style: TextStyle(fontSize: 10.5, color: AppTheme.mint),
                    ),
                  ],
                ),
              ),
              if (widget.cuenta.renglones > 0)
                GlassChip(
                  label: '${widget.cuenta.renglones} en cuenta',
                  icon: Icons.shopping_cart_outlined,
                  color: AppTheme.sand,
                  textColor: AppTheme.sand,
                  fontSize: 10.5,
                ),
            ],
          ),
          const SizedBox(height: 9),
          GlassTextField(
            controller: _busqueda,
            hint: 'Buscar producto...',
            icon: Icons.search_rounded,
            onChanged: _onChanged,
            textInputAction: TextInputAction.search,
            suffix: _busqueda.text.isEmpty
                ? null
                : GlassIconButton(
                    icon: Icons.close_rounded,
                    size: 32,
                    iconSize: 16,
                    tooltip: 'Limpiar',
                    onPressed: () {
                      _busqueda.clear();
                      _buscar('');
                    },
                  ),
          ),
          if (_buscando) ...[
            const SizedBox(height: 6),
            const LinearProgressIndicator(minHeight: 2),
          ],
          const SizedBox(height: 8),
          if (_cargando)
            const SizedBox(
              height: 120,
              child: GlassLoading(message: 'Buscando productos...'),
            )
          else if (_error != null)
            GlassErrorBox(message: _error!)
          else if (_resultados.isEmpty)
            const SizedBox(
              height: 100,
              child: GlassEmptyState(
                icon: Icons.search_off_rounded,
                title: 'Sin resultados',
                message: 'Prueba con otro nombre, código o especificación.',
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 330),
              child: ListView.separated(
                shrinkWrap: true,
                addAutomaticKeepAlives: false,
                scrollCacheExtent: ScrollCacheExtent.pixels(250),
                padding: EdgeInsets.zero,
                itemCount: _resultados.length,
                separatorBuilder: (_, _) => const SizedBox(height: 7),
                itemBuilder: (context, index) => _ResultadoCard(
                  producto: _resultados[index],
                  cantidad: _cantidadDe(_resultados[index]),
                  onMenos: () => _ajustarCantidad(_resultados[index], -1),
                  onMas: () => _ajustarCantidad(_resultados[index], 1),
                  onCantidad: () => _abrirCantidad(_resultados[index]),
                  onAgregar: () => _agregar(_resultados[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResultadoCard extends StatelessWidget {
  const _ResultadoCard({
    required this.producto,
    required this.cantidad,
    required this.onMenos,
    required this.onMas,
    required this.onCantidad,
    required this.onAgregar,
  });

  final Producto producto;
  final int cantidad;
  final VoidCallback onMenos;
  final VoidCallback onMas;
  final VoidCallback onCantidad;
  final VoidCallback onAgregar;

  @override
  Widget build(BuildContext context) {
    final specs = producto.especificacionesTexto;
    final faltaPrecio = producto.faltaPrecio;

    return GlassContainer(
      padding: const EdgeInsets.all(10),
      borderRadius: 14,
      showShadow: false,
      // Fila repetida de resultados: sin BackdropFilter.
      blur: 0,
      borderColor: faltaPrecio
          ? AppTheme.amber.withValues(alpha: 0.45)
          : AppTheme.glassBorder,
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
          if (specs.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              specs,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppTheme.mint),
            ),
          ],
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GlassChip(
                label: producto.categoria,
                icon: Icons.label_outline_rounded,
                color: AppTheme.sand,
                textColor: AppTheme.sand,
                fontSize: 10,
              ),
              Text(
                formatMoney(producto.precioVenta),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: faltaPrecio ? AppTheme.amber : AppTheme.ivory,
                ),
              ),
              GlassChip(
                // Informativo: no bloquea la venta.
                label: 'Stock ${producto.cantidad}',
                color: AppTheme.mint,
                textColor: AppTheme.mint,
                fontSize: 10,
              ),
              if (faltaPrecio)
                const GlassChip(
                  label: 'Falta precio',
                  icon: Icons.warning_amber_rounded,
                  color: AppTheme.amber,
                  textColor: AppTheme.amber,
                  fontSize: 10,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              GlassIconButton(
                icon: Icons.remove_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.silverMuted,
                tooltip: 'Menos',
                onPressed: cantidad <= 1 ? null : onMenos,
              ),
              const SizedBox(width: 6),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onCantidad,
                  child: Container(
                    width: 62,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xCC334B51),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0x99526A6F)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$cantidad',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.ivory,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          Icons.edit_rounded,
                          size: 12,
                          color: AppTheme.sand,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.add_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.sand,
                tooltip: 'Más',
                onPressed: onMas,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassButton(
                  label: '+ Agregar al carrito',
                  icon: Icons.add_shopping_cart_rounded,
                  primary: true,
                  fontSize: 13,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 11,
                  ),
                  onPressed: faltaPrecio ? null : onAgregar,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Selector de método del cobro con el panel de búsqueda o el escáner.
class MethodSelector extends StatelessWidget {
  const MethodSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  /// 'search', 'scanner', 'manual' o 'dictar'.
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.velvetSurface.withValues(alpha: 0.70),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _MetodoTab(
              label: 'Buscar y agregar',
              icon: Icons.manage_search_rounded,
              selected: selected == 'search',
              onTap: () => onChanged('search'),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _MetodoTab(
              label: 'Escanear código',
              icon: Icons.qr_code_scanner_rounded,
              selected: selected == 'scanner',
              onTap: () => onChanged('scanner'),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _MetodoTab(
              label: 'Monto manual',
              icon: Icons.dialpad_rounded,
              selected: selected == 'manual',
              onTap: () => onChanged('manual'),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _MetodoTab(
              label: 'Dictar',
              icon: Icons.mic_rounded,
              selected: selected == 'dictar',
              onTap: () => onChanged('dictar'),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetodoTab extends StatelessWidget {
  const _MetodoTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.slateSecondary.withValues(alpha: 0.95)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 17,
                color: selected ? AppTheme.sand : AppTheme.mint,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? AppTheme.sand : AppTheme.ivory,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
