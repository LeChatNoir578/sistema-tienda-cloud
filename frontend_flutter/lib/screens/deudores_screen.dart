import 'package:flutter/material.dart';

import '../config/screen_theme.dart';
import '../dialogs/agregar_deudor_dialog.dart';
import '../dialogs/pagar_deudor_dialog.dart';
import '../models/deudor.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';

/// Fiado / Deudores: cuentas por cobrar con abonos y liquidación.
class DeudoresScreen extends StatefulWidget {
  const DeudoresScreen({
    super.key,
    this.api,
    this.carrito = const <DeudorItem>[],
  });

  /// Cliente opcional (pruebas); en producción se crea uno propio.
  final ApiService? api;

  /// Productos del carrito actual para jalarlos a una cuenta de fiado.
  final List<DeudorItem> carrito;

  static Route<void> route({List<DeudorItem> carrito = const <DeudorItem>[]}) {
    return MaterialPageRoute<void>(
      builder: (_) => DeudoresScreen(carrito: carrito),
    );
  }

  @override
  State<DeudoresScreen> createState() => _DeudoresScreenState();
}

class _DeudoresScreenState extends State<DeudoresScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;

  DeudoresResumen _resumen = const DeudoresResumen();
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _cargar();
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    if (mounted) {
      setState(() {
        if (_resumen.deudores.isEmpty) {
          _cargando = true;
        }
        _error = null;
      });
    }
    try {
      final resumen = await _api.getDeudores();
      if (!mounted) {
        return;
      }
      setState(() {
        _resumen = resumen;
        _cargando = false;
        _error = null;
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
        _error = 'No se pudo cargar la lista de deudores.';
        _cargando = false;
      });
    }
  }

  void _snack(String mensaje) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  Future<void> _abrirAgregar({Deudor? deudor}) async {
    final resultado = await AgregarDeudorDialog.show(
      context,
      api: _api,
      deudor: deudor,
      carrito: deudor == null ? widget.carrito : const <DeudorItem>[],
      theme: _theme,
    );
    if (!mounted || resultado == null) {
      return;
    }
    _snack(
      deudor == null
          ? 'Cuenta de ${resultado.nombre} guardada.'
          : 'Anotado a ${resultado.nombre}. Debe ${formatMoney(resultado.totalDeuda)}.',
    );
    await _cargar();
  }

  Future<void> _abrirPagar(Deudor deudor) async {
    final resultado = await PagarDeudorDialog.show(
      context,
      api: _api,
      deudor: deudor,
      theme: _theme,
    );
    if (!mounted || resultado == null) {
      return;
    }
    _snack(
      resultado.liquidado
          ? '${deudor.nombre} liquidó su cuenta'
          : 'Abono registrado. Resta: ${formatMoney(resultado.restante)}',
    );
    await _cargar();
  }

  Future<void> _eliminar(Deudor deudor) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Eliminar cuenta?'),
        content: Text(
          'Se borrará la cuenta de ${deudor.nombre} '
          '(${formatMoney(deudor.totalDeuda)}). Esto no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Eliminar',
              style: TextStyle(color: AppTheme.terracottaLight),
            ),
          ),
        ],
      ),
    );
    if (confirmar != true) {
      return;
    }
    try {
      final mensaje = await _api.eliminarDeudor(deudor.id);
      if (!mounted) {
        return;
      }
      _snack(mensaje);
      await _cargar();
    } on ApiException catch (error) {
      if (mounted) {
        _snack(error.message);
      }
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
                const SizedBox(height: 12),
                _buildResumen(),
                const SizedBox(height: 12),
                Expanded(child: _buildLista()),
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
      child: Row(
        children: [
          const GlassIcon(
            icon: Icons.people_alt_outlined,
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
                  'Fiado / Deudores',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.ivory,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Quién debe, qué se llevó y sus abonos',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Actualizar',
            onPressed: _cargando ? null : _cargar,
          ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Volver',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _buildResumen() {
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compacto = constraints.maxWidth < 480;
          final totales = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'TOTAL FIADO POR COBRAR',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: AppTheme.mint.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatMoney(_resumen.granTotal),
                  style: const TextStyle(
                    fontSize: 38,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    color: AppTheme.sand,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${_resumen.deudores.length} '
                '${_resumen.deudores.length == 1 ? 'persona con cuenta pendiente' : 'personas con cuenta pendiente'}',
                style: const TextStyle(fontSize: 12, color: AppTheme.roseMuted),
              ),
            ],
          );
          final boton = GlassButton(
            label: '+ Agregar Deudor',
            icon: Icons.person_add_alt_1_rounded,
            primary: true,
            expanded: !compacto,
            fontSize: 15,
            onPressed: () => _abrirAgregar(),
          );

          if (compacto) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                totales,
                const SizedBox(height: 12),
                boton,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: totales),
              const SizedBox(width: 16),
              boton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildLista() {
    if (_cargando) {
      return const GlassLoading(message: 'Cargando deudores...');
    }
    if (_error != null && _resumen.deudores.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _error!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargar,
          ),
        ),
      );
    }
    if (_resumen.deudores.isEmpty) {
      return GlassEmptyState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'Sin cuentas pendientes',
        message:
            'Cuando alguien saque fiado, registra qué se llevó y cuánto debe.',
        action: SizedBox(
          width: 210,
          child: GlassButton(
            label: 'Agregar deudor',
            icon: Icons.person_add_alt_1_rounded,
            primary: true,
            onPressed: () => _abrirAgregar(),
          ),
        ),
      );
    }

    // Lista perezosa: sólo se construyen las tarjetas visibles.
    return ListView.builder(
      key: const PageStorageKey<String>('deudores_list'),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _resumen.deudores.length,
      itemBuilder: (context, index) {
        final deudor = _resumen.deudores[index];
        return Padding(
          key: ValueKey(deudor.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _DeudorCard(
            deudor: deudor,
            onCargar: () => _abrirAgregar(deudor: deudor),
            onPagar: () => _abrirPagar(deudor),
            onEliminar: () => _eliminar(deudor),
          ),
        );
      },
    );
  }
}

class _DeudorCard extends StatelessWidget {
  const _DeudorCard({
    required this.deudor,
    required this.onCargar,
    required this.onPagar,
    required this.onEliminar,
  });

  final Deudor deudor;
  final VoidCallback onCargar;
  final VoidCallback onPagar;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
    final items = deudor.itemsTexto;
    final motivo = deudor.motivo ?? '';
    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      // Tarjeta repetida en lista: sin BackdropFilter.
      blur: 0,
      borderColor: const Color(0x595B5A66),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xCC262C3E), Color(0xB3262C3E)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GlassIcon(
                icon: Icons.person_outline_rounded,
                size: 40,
                iconSize: 21,
                color: AppTheme.sand,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      deudor.nombre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.sandLight,
                      ),
                    ),
                    if (motivo.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        motivo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: AppTheme.roseMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 36,
                iconSize: 18,
                color: AppTheme.roseMuted,
                tooltip: 'Eliminar cuenta',
                onPressed: onEliminar,
              ),
            ],
          ),
          if (items.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.shopping_basket_outlined,
                  size: 15,
                  color: AppTheme.mint,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    items,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: AppTheme.mint,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  'DEBE',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: AppTheme.mint.withValues(alpha: 0.85),
                  ),
                ),
              ),
              Text(
                formatMoney(deudor.totalDeuda),
                style: const TextStyle(
                  fontSize: 26,
                  height: 1,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: AppTheme.sand,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '+ Anotar más',
                  icon: Icons.add_rounded,
                  fontSize: 13.5,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  onPressed: onCargar,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: 'Pagar / Abonar',
                  icon: Icons.payments_outlined,
                  primary: true,
                  fontSize: 13.5,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  onPressed: onPagar,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
