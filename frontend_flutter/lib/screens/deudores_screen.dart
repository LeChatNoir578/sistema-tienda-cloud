import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../config/screen_theme.dart';
import '../utils/navigation.dart';
import '../dialogs/agregar_deudor_dialog.dart';
import '../dialogs/agregar_encargo_dialog.dart';
import '../dialogs/agregar_importe_dialog.dart';
import '../dialogs/pagar_deudor_dialog.dart';
import '../models/deudor.dart';
import '../models/extra.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/whatsapp.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import '../widgets/responsive_layout.dart';

/// Fiado / Deudores con tres secciones: Deudores, Importes y Encargos.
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
    return instantRoute<void>(DeudoresScreen(carrito: carrito));
  }

  @override
  State<DeudoresScreen> createState() => _DeudoresScreenState();
}

class _DeudoresScreenState extends State<DeudoresScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;

  /// Un único controlador de scroll para la sección activa.
  final ScrollController _scroll = ScrollController();

  int _seccion = 0; // 0 Deudores · 1 Importes · 2 Encargos

  DeudoresResumen _resumen = const DeudoresResumen();
  List<Deposito> _depositos = <Deposito>[];
  List<Encargo> _encargos = <Encargo>[];

  bool _cargandoDeudores = true;
  bool _cargandoDepositos = false;
  bool _cargandoEncargos = false;
  bool _depositosListos = false;
  bool _encargosListos = false;

  String? _errorDeudores;
  String? _errorDepositos;
  String? _errorEncargos;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _cargarDeudores();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _api.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Carga
  // ---------------------------------------------------------------------
  Future<void> _cargarDeudores() async {
    if (mounted) {
      setState(() {
        if (_resumen.deudores.isEmpty) {
          _cargandoDeudores = true;
        }
        _errorDeudores = null;
      });
    }
    try {
      final resumen = await _api.getDeudores();
      if (!mounted) {
        return;
      }
      setState(() {
        _resumen = resumen;
        _cargandoDeudores = false;
        _errorDeudores = null;
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorDeudores = error.message;
        _cargandoDeudores = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorDeudores = 'No se pudo cargar la lista de deudores.';
        _cargandoDeudores = false;
      });
    }
  }

  Future<void> _cargarDepositos() async {
    if (mounted) {
      setState(() {
        _cargandoDepositos = true;
        _errorDepositos = null;
      });
    }
    try {
      final lista = await _api.getDepositos();
      if (!mounted) {
        return;
      }
      setState(() {
        _depositos = lista;
        _depositosListos = true;
        _cargandoDepositos = false;
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorDepositos = error.message;
        _cargandoDepositos = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorDepositos = 'No se pudieron cargar los importes.';
        _cargandoDepositos = false;
      });
    }
  }

  Future<void> _cargarEncargos() async {
    if (mounted) {
      setState(() {
        _cargandoEncargos = true;
        _errorEncargos = null;
      });
    }
    try {
      final lista = await _api.getEncargos();
      if (!mounted) {
        return;
      }
      setState(() {
        _encargos = lista;
        _encargosListos = true;
        _cargandoEncargos = false;
      });
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorEncargos = error.message;
        _cargandoEncargos = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorEncargos = 'No se pudieron cargar los encargos.';
        _cargandoEncargos = false;
      });
    }
  }

  void _cambiarSeccion(int seccion) {
    if (_seccion == seccion) {
      return;
    }
    setState(() => _seccion = seccion);
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
    if (seccion == 1 && !_depositosListos && !_cargandoDepositos) {
      _cargarDepositos();
    }
    if (seccion == 2 && !_encargosListos && !_cargandoEncargos) {
      _cargarEncargos();
    }
  }

  // ---------------------------------------------------------------------
  // Actualización local en memoria (sin recargar listas)
  // ---------------------------------------------------------------------
  void _aplicarDeudor(Deudor deudor) {
    final lista = [..._resumen.deudores];
    final index = lista.indexWhere((item) => item.id == deudor.id);
    if (deudor.totalDeuda <= 0) {
      if (index >= 0) {
        lista.removeAt(index);
      }
    } else if (index >= 0) {
      lista[index] = deudor;
    } else {
      lista.add(deudor);
      lista.sort(
        (a, b) => a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()),
      );
    }
    _resumen = DeudoresResumen(
      deudores: lista,
      granTotal: lista.fold<double>(
        0,
        (total, item) => total + item.totalDeuda,
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Acciones
  // ---------------------------------------------------------------------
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
    setState(() => _aplicarDeudor(resultado));
    _snack(
      deudor == null
          ? 'Cuenta de ${resultado.nombre} guardada.'
          : 'Anotado a ${resultado.nombre}. Debe ${formatMoney(resultado.totalDeuda)}.',
    );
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
    setState(() {
      if (resultado.liquidado) {
        _aplicarDeudor(deudor.copyWith(totalDeuda: 0));
      } else {
        _aplicarDeudor(deudor.copyWith(totalDeuda: resultado.restante));
      }
    });
    _snack(
      resultado.liquidado
          ? '${deudor.nombre} liquidó su cuenta'
          : 'Abono registrado. Resta: ${formatMoney(resultado.restante)}',
    );
  }

  Future<void> _eliminarDeudor(Deudor deudor) async {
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
              'Sí, borrar',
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
      setState(() => _aplicarDeudor(deudor.copyWith(totalDeuda: 0)));
      _snack(mensaje);
    } on ApiException catch (error) {
      if (mounted) {
        _snack(error.message);
      }
    }
  }

  Future<void> _abrirImporte() async {
    final creado = await AgregarImporteDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || creado == null) {
      return;
    }
    setState(() => _depositos = [creado, ..._depositos]);
    _snack('Importe de ${creado.nombre} guardado.');
  }

  Future<void> _entregarImporte(Deposito deposito) async {
    try {
      final mensaje = await _api.eliminarDeposito(deposito.id);
      if (!mounted) {
        return;
      }
      setState(
        () => _depositos = _depositos
            .where((item) => item.id != deposito.id)
            .toList(),
      );
      _snack(mensaje);
    } on ApiException catch (error) {
      if (mounted) {
        _snack(error.message);
      }
    }
  }

  Future<void> _abrirEncargo() async {
    final creado = await AgregarEncargoDialog.show(
      context,
      api: _api,
      theme: _theme,
    );
    if (!mounted || creado == null) {
      return;
    }
    setState(() => _encargos = [creado, ..._encargos]);
    _snack('Encargo de ${creado.nombre} guardado.');
  }

  Future<void> _entregarEncargo(Encargo encargo) async {
    try {
      final mensaje = await _api.eliminarEncargo(encargo.id);
      if (!mounted) {
        return;
      }
      setState(
        () => _encargos = _encargos
            .where((item) => item.id != encargo.id)
            .toList(),
      );
      _snack(mensaje);
    } on ApiException catch (error) {
      if (mounted) {
        _snack(error.message);
      }
    }
  }

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------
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
          child: ResponsiveCenter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTopBar(),
                  const SizedBox(height: 10),
                  _buildSeccionSelector(),
                  const SizedBox(height: 10),
                  Expanded(
                    child: switch (_seccion) {
                      1 => _buildSeccionImportes(),
                      2 => _buildSeccionEncargos(),
                      _ => _buildSeccionDeudores(),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final etiquetaFiado = AppSettings.countryConfig.labels.credit;
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 20,
      child: Row(
        children: [
          GlassIcon(
            icon: Icons.people_alt_outlined,
            size: 44,
            iconSize: 22,
            color: AppTheme.countryAccent,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$etiquetaFiado / Deudores',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.ivory,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Deudores, envases y encargos',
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

  Widget _buildSeccionSelector() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.glassSurface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SeccionTab(
              label: AppSettings.t('deudores'),
              icon: Icons.account_balance_wallet_outlined,
              selected: _seccion == 0,
              onTap: () => _cambiarSeccion(0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SeccionTab(
              label: AppSettings.t('importes'),
              icon: Icons.local_drink_outlined,
              selected: _seccion == 1,
              onTap: () => _cambiarSeccion(1),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SeccionTab(
              label: AppSettings.t('encargos'),
              icon: Icons.receipt_long_outlined,
              selected: _seccion == 2,
              onTap: () => _cambiarSeccion(2),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------ Deudores ------------------------------
  Widget _buildSeccionDeudores() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ResumenZona(
          titulo: 'TOTAL FIADO POR COBRAR',
          valor: formatMoney(_resumen.granTotal),
          detalle:
              '${_resumen.deudores.length} ${_resumen.deudores.length == 1 ? 'persona con cuenta pendiente' : 'personas con cuenta pendiente'}',
          icon: Icons.account_balance_wallet_outlined,
          labelBoton: '+ Agregar Deudor',
          onBoton: () => _abrirAgregar(),
        ),
        const SizedBox(height: 10),
        Expanded(child: _buildListaDeudores()),
      ],
    );
  }

  Widget _buildListaDeudores() {
    if (_cargandoDeudores) {
      return const GlassLoading(message: 'Cargando deudores...');
    }
    if (_errorDeudores != null && _resumen.deudores.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _errorDeudores!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargarDeudores,
          ),
        ),
      );
    }
    if (_resumen.deudores.isEmpty) {
      return GlassEmptyState(
        icon: Icons.account_balance_wallet_outlined,
        title: 'Aún no hay deudores anotados',
        message:
            'Toca el botón de arriba para agregar el primero: anota qué se llevó y cuánto debe.',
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

    return ListView.builder(
      key: const PageStorageKey<String>('deudores_list'),
      controller: _scroll,
      addAutomaticKeepAlives: false,
      scrollCacheExtent: ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _resumen.deudores.length,
      itemBuilder: (context, index) {
        final deudor = _resumen.deudores[index];
        return Padding(
          key: ValueKey(deudor.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _DeudorCard(
            deudor: deudor,
            puedeEliminar: ApiConfig.isOwner,
            onCargar: () => _abrirAgregar(deudor: deudor),
            onPagar: () => _abrirPagar(deudor),
            onEliminar: () => _eliminarDeudor(deudor),
          ),
        );
      },
    );
  }

  // ------------------------------ Importes ------------------------------
  Widget _buildSeccionImportes() {
    final totalEnvases = _depositos.fold<int>(
      0,
      (total, item) => total + item.envases,
    );
    final totalDinero = _depositos.fold<double>(
      0,
      (total, item) => total + item.dineroARegresar,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ResumenZona(
          titulo: 'ENVASES PENDIENTES',
          valor: formatMoney(totalDinero),
          detalle: '$totalEnvases envases · ${_depositos.length} registros',
          icon: Icons.local_drink_outlined,
          labelBoton: '+ Agregar Importe',
          onBoton: _abrirImporte,
        ),
        const SizedBox(height: 10),
        Expanded(child: _buildListaImportes()),
      ],
    );
  }

  Widget _buildListaImportes() {
    if (_cargandoDepositos) {
      return const GlassLoading(message: 'Cargando importes...');
    }
    if (_errorDepositos != null && _depositos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _errorDepositos!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargarDepositos,
          ),
        ),
      );
    }
    if (_depositos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.local_drink_outlined,
        title: 'Aún no hay envases anotados',
        message:
            'Toca el botón de arriba para agregar el primero: envases que te dejaron o prestaste.',
        action: SizedBox(
          width: 210,
          child: GlassButton(
            label: 'Agregar importe',
            icon: Icons.add_rounded,
            primary: true,
            onPressed: _abrirImporte,
          ),
        ),
      );
    }

    return ListView.builder(
      key: const PageStorageKey<String>('importes_list'),
      controller: _scroll,
      addAutomaticKeepAlives: false,
      scrollCacheExtent: ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _depositos.length,
      itemBuilder: (context, index) {
        final deposito = _depositos[index];
        return Padding(
          key: ValueKey(deposito.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _ImporteCard(
            deposito: deposito,
            onEntregar: () => _entregarImporte(deposito),
          ),
        );
      },
    );
  }

  // ------------------------------ Encargos ------------------------------
  Widget _buildSeccionEncargos() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ResumenZona(
          titulo: 'ENCARGOS PENDIENTES',
          valor: '${_encargos.length}',
          detalle: 'pedidos por entregar',
          icon: Icons.receipt_long_outlined,
          labelBoton: '+ Agregar Encargo',
          onBoton: _abrirEncargo,
        ),
        const SizedBox(height: 10),
        Expanded(child: _buildListaEncargos()),
      ],
    );
  }

  Widget _buildListaEncargos() {
    if (_cargandoEncargos) {
      return const GlassLoading(message: 'Cargando encargos...');
    }
    if (_errorEncargos != null && _encargos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _errorEncargos!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargarEncargos,
          ),
        ),
      );
    }
    if (_encargos.isEmpty) {
      return GlassEmptyState(
        icon: Icons.receipt_long_outlined,
        title: 'Aún no hay encargos',
        message:
            'Toca el botón de arriba para agregar el primero: lo que te piden, listo al entregar.',
        action: SizedBox(
          width: 210,
          child: GlassButton(
            label: 'Agregar encargo',
            icon: Icons.add_rounded,
            primary: true,
            onPressed: _abrirEncargo,
          ),
        ),
      );
    }

    return ListView.builder(
      key: const PageStorageKey<String>('encargos_list'),
      controller: _scroll,
      addAutomaticKeepAlives: false,
      scrollCacheExtent: ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _encargos.length,
      itemBuilder: (context, index) {
        final encargo = _encargos[index];
        return Padding(
          key: ValueKey(encargo.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _EncargoCard(
            encargo: encargo,
            onEntregar: () => _entregarEncargo(encargo),
          ),
        );
      },
    );
  }
}

// -------------------------------------------------------------------------
// Widgets de la zona
// -------------------------------------------------------------------------

/// Selector de sección: Deudores | Importes | Encargos.
class _SeccionTab extends StatelessWidget {
  const _SeccionTab({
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
            color: selected ? AppTheme.accentActual : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? AppTheme.onAccentActual : AppTheme.sand,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? AppTheme.onAccentActual : AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tarjeta resumen de una sección con acción principal.
class _ResumenZona extends StatelessWidget {
  const _ResumenZona({
    required this.titulo,
    required this.valor,
    required this.detalle,
    required this.icon,
    required this.labelBoton,
    required this.onBoton,
  });

  final String titulo;
  final String valor;
  final String detalle;
  final IconData icon;
  final String labelBoton;
  final VoidCallback onBoton;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.debtorSurface, // #09221F
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compacto = constraints.maxWidth < 480;
          final totales = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: AppTheme.debtorText),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      titulo,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: AppTheme.debtorText.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  valor,
                  style: TextStyle(
                    fontSize: 36,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                    color: AppTheme.sand,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detalle,
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.debtorText.withValues(alpha: 0.80),
                ),
              ),
            ],
          );
          final boton = GlassButton(
            label: labelBoton,
            icon: Icons.add_rounded,
            expanded: !compacto,
            fontSize: 14.5,
            padding: const EdgeInsets.symmetric(vertical: 13),
            foreground: AppTheme.debtorSurface,
            filled: true,
            tint: AppTheme.debtorText,
            onPressed: onBoton,
          );

          if (compacto) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [totales, const SizedBox(height: 12), boton],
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
}

/// Contenedor de tarjeta interna de la zona (esmeralda nocturno).
class _ZonaCard extends StatelessWidget {
  const _ZonaCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.debtorSurface, // #09221F
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: child,
    );
  }
}

class _DeudorCard extends StatelessWidget {
  const _DeudorCard({
    required this.deudor,
    required this.onCargar,
    required this.onPagar,
    required this.onEliminar,
    this.puedeEliminar = true,
  });

  final Deudor deudor;

  /// El cajero no puede borrar cuentas (solo el dueño).
  final bool puedeEliminar;
  final VoidCallback onCargar;
  final VoidCallback onPagar;
  final VoidCallback onEliminar;

  @override
  Widget build(BuildContext context) {
    final items = deudor.itemsTexto;
    final motivo = deudor.motivo ?? '';
    return _ZonaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.person_outline_rounded,
                size: 30,
                color: AppTheme.debtorText,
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
                        color: AppTheme.debtorText,
                      ),
                    ),
                    if (motivo.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        motivo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.3,
                          color: AppTheme.debtorText.withValues(alpha: 0.72),
                        ),
                      ),
                    ],
                    if ((deudor.creadoPor ?? '').isNotEmpty ||
                        (deudor.ultimoMovimientoPor ?? '').isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        [
                          if ((deudor.creadoPor ?? '').isNotEmpty)
                            'Anotó: ${deudor.creadoPor}',
                          if ((deudor.ultimoMovimientoPor ?? '').isNotEmpty)
                            'Último: ${deudor.ultimoMovimientoPor}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: AppTheme.debtorText.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              GlassIconButton(
                icon: Icons.chat_rounded,
                size: 36,
                iconSize: 18,
                color: AppTheme.mint,
                tooltip: 'Recordar por WhatsApp',
                onPressed: () => abrirWhatsApp(
                  AppSettings.t('wa_recordatorio')
                      .replaceAll('{nombre}', deudor.nombre)
                      .replaceAll('{saldo}', formatMoney(deudor.totalDeuda))
                      .replaceAll('{tienda}', ApiConfig.nombreVisible),
                  telefono: AppSettings.telefonoCompleto(deudor.telefono),
                ),
              ),
              if (puedeEliminar)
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
                Icon(
                  Icons.shopping_basket_outlined,
                  size: 15,
                  color: AppTheme.debtorText.withValues(alpha: 0.8),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    items,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: AppTheme.debtorText.withValues(alpha: 0.9),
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
                    color: AppTheme.debtorText.withValues(alpha: 0.8),
                  ),
                ),
              ),
              Text(
                formatMoney(deudor.totalDeuda),
                style: TextStyle(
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

class _ImporteCard extends StatelessWidget {
  const _ImporteCard({required this.deposito, required this.onEntregar});

  final Deposito deposito;
  final VoidCallback onEntregar;

  @override
  Widget build(BuildContext context) {
    return _ZonaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.local_drink_outlined,
                size: 28,
                color: AppTheme.debtorText,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  deposito.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.debtorText,
                  ),
                ),
              ),
              Flexible(
                child: Text(
                  '${deposito.envases} ${deposito.envases == 1 ? 'envase' : 'envases'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.debtorText.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (deposito.prestado)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppTheme.debtorText.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppTheme.debtorText.withValues(alpha: 0.35),
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.swap_horiz_rounded,
                    size: 15,
                    color: AppTheme.debtorText,
                  ),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Envase prestado (sin devolución)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.debtorText,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Regresar',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.debtorText.withValues(alpha: 0.8),
                    ),
                  ),
                ),
                Text(
                  formatMoney(deposito.dineroARegresar),
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.sand,
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          GlassButton(
            label: 'Marcar como entregado / resuelto',
            icon: Icons.check_circle_outline_rounded,
            filled: true,
            tint: AppTheme.debtorText,
            foreground: AppTheme.debtorSurface,
            fontSize: 13.5,
            padding: const EdgeInsets.symmetric(vertical: 12),
            onPressed: onEntregar,
          ),
        ],
      ),
    );
  }
}

class _EncargoCard extends StatelessWidget {
  const _EncargoCard({required this.encargo, required this.onEntregar});

  final Encargo encargo;
  final VoidCallback onEntregar;

  @override
  Widget build(BuildContext context) {
    return _ZonaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.receipt_long_outlined,
                size: 28,
                color: AppTheme.debtorText,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  encargo.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.debtorText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            encargo.descripcion,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.4,
              color: AppTheme.debtorText.withValues(alpha: 0.92),
            ),
          ),
          const SizedBox(height: 10),
          GlassButton(
            label: 'Completado / Entregado',
            icon: Icons.check_circle_outline_rounded,
            filled: true,
            tint: AppTheme.debtorText,
            foreground: AppTheme.debtorSurface,
            fontSize: 13.5,
            padding: const EdgeInsets.symmetric(vertical: 12),
            onPressed: onEntregar,
          ),
        ],
      ),
    );
  }
}
