import 'dart:async';

import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../dialogs/add_product_dialog.dart';
import '../dialogs/remove_product_dialog.dart';
import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/product_card.dart';
import 'login_screen.dart';

/// Pantalla 2: dashboard de una sola vista con búsqueda, acciones y grid.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(builder: (_) => const DashboardScreen());
  }

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final ApiService _api = ApiService();
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _ajustando = <String>{};

  List<Producto> _productos = [];
  Timer? _debounce;
  int _requestId = 0;

  bool _cargando = true;
  bool _buscando = false;
  bool _saliendo = false;
  String? _error;
  late String _tienda;
  ScreenTheme _theme = ScreenTheme.dashboardFallback;

  @override
  void initState() {
    super.initState();
    _tienda = ApiConfig.tienda ?? 'Mi Tienda';
    _cargarTema();
    _cargar();
  }

  Future<void> _cargarTema() async {
    final theme = await ScreenTheme.load(
      'assets/config/dashboard_theme.json',
      fallback: ScreenTheme.dashboardFallback,
    );
    if (mounted) {
      setState(() => _theme = theme);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _api.dispose();
    super.dispose();
  }

  int get _totalUnidades =>
      _productos.fold<int>(0, (total, producto) => total + producto.cantidad);

  Future<void> _cargar({String? q}) async {
    final requestId = ++_requestId;
    final termino = q ?? _searchController.text;
    final primeraCarga = _productos.isEmpty;

    if (primeraCarga) {
      setState(() {
        _cargando = true;
        _error = null;
      });
    } else {
      setState(() {
        _buscando = true;
        _error = null;
      });
    }

    try {
      final productos = await _api.getProductos(q: termino);
      if (!mounted || requestId != _requestId) {
        return;
      }
      setState(() {
        _productos = productos;
        _cargando = false;
        _buscando = false;
        _error = null;
      });
    } on ApiException catch (error) {
      if (!mounted || requestId != _requestId) {
        return;
      }
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
        return;
      }
      final habiaProductos = _productos.isNotEmpty;
      setState(() {
        _error = error.message;
        _cargando = false;
        _buscando = false;
      });
      if (habiaProductos) {
        _snack(error.message);
      }
    } catch (_) {
      if (!mounted || requestId != _requestId) {
        return;
      }
      final habiaProductos = _productos.isNotEmpty;
      final mensaje = 'No se pudo cargar el inventario. Revisa la API.';
      setState(() {
        _error = mensaje;
        _cargando = false;
        _buscando = false;
      });
      if (habiaProductos) {
        _snack(mensaje);
      }
    }
  }

  Future<void> _refrescar() => _cargar(q: _searchController.text);

  void _onBuscar(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 320), () {
      if (mounted) {
        _cargar(q: value);
      }
    });
  }

  void _limpiarBusqueda() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {});
    _cargar(q: '');
  }

  Future<void> _ajustar(Producto producto, int delta) async {
    if (_ajustando.contains(producto.id)) {
      return;
    }
    if (delta < 0 && producto.sinStock) {
      _snack('${producto.nombre} no tiene existencias para quitar.');
      return;
    }

    setState(() => _ajustando.add(producto.id));
    try {
      final actualizado = await _api.ajustarStock(producto.id, delta);
      if (!mounted) {
        return;
      }
      setState(() {
        final index = _productos.indexWhere((item) => item.id == producto.id);
        if (index >= 0) {
          _productos[index] = actualizado;
        }
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      if (error.esNoAutorizado) {
        _manejarSesionExpirada();
      } else {
        _snack(error.message);
      }
    } catch (_) {
      if (mounted) {
        _snack('No se pudo ajustar el stock.');
      }
    } finally {
      if (mounted) {
        setState(() => _ajustando.remove(producto.id));
      }
    }
  }

  Future<void> _abrirAgregar() async {
    final creado = await AddProductDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || creado != true) {
      return;
    }
    _snack('Producto agregado al inventario.');
    await _cargar(q: _searchController.text);
  }

  Future<void> _abrirQuitar() async {
    final mensaje = await RemoveProductDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || mensaje == null) {
      return;
    }
    _snack(mensaje);
    await _cargar(q: _searchController.text);
  }

  void _manejarSesionExpirada() {
    if (_saliendo) {
      return;
    }
    _cerrarSesion(expirada: true);
  }

  Future<void> _cerrarSesion({bool expirada = false}) async {
    if (_saliendo) {
      return;
    }
    setState(() => _saliendo = true);
    await ApiConfig.clearSession();
    if (!mounted) {
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      LoginScreen.route(
        mensaje: expirada ? 'Tu sesión expiró. Inicia sesión de nuevo.' : null,
      ),
      (route) => false,
    );
  }

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final desktop = constraints.maxWidth >= 1000;
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  desktop ? 24 : 14,
                  14,
                  desktop ? 24 : 14,
                  desktop ? 20 : 14,
                ),
                child: Column(
                  children: [
                    _buildTopBar(),
                    SizedBox(height: desktop ? 18 : 12),
                    Expanded(
                      child: desktop
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(
                                  width: 302,
                                  child: _buildActionPanel(),
                                ),
                                const SizedBox(width: 18),
                                Expanded(child: _buildProductsPanel()),
                              ],
                            )
                          : Column(
                              children: [
                                _buildActionPanel(horizontal: true),
                                const SizedBox(height: 12),
                                Expanded(child: _buildProductsPanel()),
                              ],
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      borderRadius: 20,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 760;

          final brand = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const GlassIcon(
                icon: Icons.storefront_rounded,
                size: 46,
                iconSize: 22,
                color: AppTheme.accent,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _tienda,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Panel de inventario · ${_productos.length} productos',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.white.withValues(alpha: 0.62),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final search = GlassTextField(
            controller: _searchController,
            hint: 'Buscar en el inventario...',
            icon: Icons.search_rounded,
            onChanged: _onBuscar,
            suffix: _searchController.text.isEmpty
                ? null
                : GlassIconButton(
                    icon: Icons.close_rounded,
                    size: 32,
                    iconSize: 16,
                    tooltip: 'Limpiar búsqueda',
                    onPressed: _limpiarBusqueda,
                  ),
          );

          final logout = GlassIconButton(
            icon: Icons.logout_rounded,
            tooltip: 'Cerrar sesión',
            onPressed: _saliendo ? null : _cerrarSesion,
          );

          if (compact) {
            return Column(
              children: [
                Row(
                  children: [
                    Expanded(child: brand),
                    const SizedBox(width: 10),
                    logout,
                  ],
                ),
                const SizedBox(height: 12),
                search,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: brand),
              const SizedBox(width: 24),
              SizedBox(width: 360, child: search),
              const SizedBox(width: 12),
              logout,
            ],
          );
        },
      ),
    );
  }

  Widget _buildActionPanel({bool horizontal = false}) {
    final agregar = _ActionTile(
      icon: Icons.add_rounded,
      title: 'Agregar producto',
      subtitle: 'Entrada de inventario',
      accent: AppTheme.accent,
      onTap: _abrirAgregar,
    );
    final quitar = _ActionTile(
      icon: Icons.remove_rounded,
      title: 'Quitar producto',
      subtitle: 'Ajustar stock o eliminar',
      accent: AppTheme.warning,
      onTap: _abrirQuitar,
    );

    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      child: Column(
        mainAxisSize: horizontal ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const GlassIcon(
                icon: Icons.touch_app_outlined,
                size: 38,
                iconSize: 18,
                color: AppTheme.accentBlue,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Acciones rápidas',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 1),
                    Text(
                      'Todo se guarda en Atlas',
                      style: TextStyle(fontSize: 10.5, color: Colors.white60),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (horizontal)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: agregar),
                const SizedBox(width: 12),
                Expanded(child: quitar),
              ],
            )
          else ...[
            agregar,
            const SizedBox(height: 12),
            quitar,
            const Spacer(),
            const SizedBox(height: 14),
            GlassContainer(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              borderRadius: 14,
              showShadow: false,
              child: Row(
                children: [
                  GlassIcon(
                    icon: Icons.analytics_outlined,
                    size: 36,
                    iconSize: 17,
                    color: AppTheme.stockColor(_totalUnidades > 0 ? 1 : 0),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$_totalUnidades unidades',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'en ${_productos.length} productos',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Colors.white.withValues(alpha: 0.58),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProductsPanel() {
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const GlassIcon(
                icon: Icons.grid_view_rounded,
                size: 38,
                iconSize: 18,
                color: AppTheme.accentBlue,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Inventario',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '$_totalUnidades unidades en existencia',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: Colors.white.withValues(alpha: 0.58),
                      ),
                    ),
                  ],
                ),
              ),
              GlassChip(
                label: '${_productos.length}',
                icon: Icons.inventory_2_outlined,
                color: AppTheme.accentBlue,
                fontSize: 10.5,
              ),
              const SizedBox(width: 8),
              GlassIconButton(
                icon: Icons.refresh_rounded,
                size: 38,
                iconSize: 18,
                tooltip: 'Actualizar inventario',
                onPressed: _buscando ? null : _refrescar,
              ),
            ],
          ),
          const SizedBox(height: 10),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: _buscando ? 1 : 0,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: const LinearProgressIndicator(minHeight: 2),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: _buildProductos()),
        ],
      ),
    );
  }

  Widget _buildProductos() {
    if (_cargando && _productos.isEmpty) {
      return const GlassLoading(message: 'Cargando inventario...');
    }

    if (_error != null && _productos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _error!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _refrescar,
          ),
        ),
      );
    }

    if (_productos.isEmpty) {
      final buscando = _searchController.text.trim().isNotEmpty;
      return GlassEmptyState(
        icon: buscando ? Icons.search_off_rounded : Icons.inventory_2_outlined,
        title: buscando ? 'Sin resultados' : 'Inventario vacío',
        message: buscando
            ? 'No hay productos que coincidan con '
                  '"${_searchController.text.trim()}".'
            : 'Agrega tu primer producto para comenzar a controlar el stock.',
        action: buscando
            ? SizedBox(
                width: 190,
                child: GlassButton(
                  label: 'Limpiar búsqueda',
                  icon: Icons.close_rounded,
                  onPressed: _limpiarBusqueda,
                ),
              )
            : SizedBox(
                width: 210,
                child: GlassButton(
                  label: 'Agregar producto',
                  icon: Icons.add_rounded,
                  primary: true,
                  onPressed: _abrirAgregar,
                ),
              ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refrescar,
      color: AppTheme.accent,
      backgroundColor: AppTheme.deepSurface,
      child: GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 2, bottom: 4, right: 2),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 340,
          mainAxisExtent: 288,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: _productos.length,
        itemBuilder: (context, index) {
          final producto = _productos[index];
          final ajustando = _ajustando.contains(producto.id);
          return ProductCard(
            key: ValueKey(producto.id),
            producto: producto,
            ajustando: ajustando,
            onMenos: ajustando || producto.sinStock
                ? null
                : () => _ajustar(producto, -1),
            onMas: ajustando ? null : () => _ajustar(producto, 1),
          );
        },
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.all(13),
      borderRadius: 16,
      showShadow: false,
      borderColor: accent.withValues(alpha: 0.38),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          accent.withValues(alpha: 0.20),
          accent.withValues(alpha: 0.05),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 210;
          return Row(
            children: [
              GlassIcon(
                icon: icon,
                size: narrow ? 38 : 46,
                iconSize: narrow ? 19 : 23,
                color: accent,
              ),
              SizedBox(width: narrow ? 9 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.3,
                        height: 1.25,
                        color: Colors.white.withValues(alpha: 0.60),
                      ),
                    ),
                  ],
                ),
              ),
              if (!narrow) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 12,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
