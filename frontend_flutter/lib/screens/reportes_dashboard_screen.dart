import 'dart:async';

import 'package:flutter/material.dart';
import '../config/app_settings.dart';
import '../theme/app_colors.dart';

import '../config/api_config.dart';
import '../utils/navigation.dart';
import '../config/screen_theme.dart';
import '../models/reporte.dart';
import '../services/api_service.dart';
import '../services/offline_snapshot.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';
import 'login_screen.dart';

/// Pantalla de Ganancias / Cortes: hoy, semana, mes e historial de tickets.
class ReportesDashboardScreen extends StatefulWidget {
  const ReportesDashboardScreen({super.key});

  static Route<void> route() {
    return instantRoute<void>(const ReportesDashboardScreen());
  }

  @override
  State<ReportesDashboardScreen> createState() =>
      _ReportesDashboardScreenState();
}

class _ReportesDashboardScreenState extends State<ReportesDashboardScreen> {
  static const List<Shadow> _sombraTexto = <Shadow>[
    Shadow(color: Color(0x73000000), blurRadius: 10, offset: Offset(0, 2)),
  ];

  final ApiService _api = ApiService();

  ResumenReportes? _resumen;
  HistoricoItem? _semanaAnterior;
  HistoricoItem? _mesAnterior;

  bool _cargando = true;
  bool _refrescando = false;
  bool _saliendo = false;
  String? _error;
  late String _tienda;
  ScreenTheme _theme = ScreenTheme.reportsFallback;

  @override
  void initState() {
    super.initState();
    _tienda = ApiConfig.nombreVisible;
    _cargarTema();
    _cargar();
  }

  Future<void> _cargarTema() async {
    final theme = await ScreenTheme.load(
      'assets/config/reportes_theme.json',
      fallback: ScreenTheme.reportsFallback,
    );
    if (mounted) {
      setState(() => _theme = theme);
    }
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  Future<void> _cargar({bool silencioso = false}) async {
    if (silencioso) {
      setState(() => _refrescando = true);
    } else {
      setState(() {
        _cargando = true;
        _error = null;
      });
    }

    try {
      final resumen = await _api.getResumenReportes();
      if (!mounted) {
        return;
      }
      unawaited(OfflineSnapshot.guardar(ventasDelDia: resumen.ultimasCuentas));
      setState(() {
        _resumen = resumen;
        _cargando = false;
        _refrescando = false;
        _error = null;
      });
      await _cargarComparativas();
    } on ApiException catch (error) {
      if (!mounted) {
        return;
      }
      if (error.esNoAutorizado) {
        await _manejarSesionExpirada();
        return;
      }
      setState(() {
        _cargando = false;
        _refrescando = false;
        if (_resumen == null) {
          _error = error.message;
        }
      });
      if (_resumen != null) {
        _snack(error.message);
      }
    } catch (_) {
      if (!mounted) {
        return;
      }
      const mensaje = 'No se pudieron cargar los cortes. Revisa tu conexión.';
      setState(() {
        _cargando = false;
        _refrescando = false;
        if (_resumen == null) {
          _error = mensaje;
        }
      });
      if (_resumen != null) {
        _snack(mensaje);
      }
    }
  }

  /// La comparativa es opcional: si falla, el resumen sigue visible.
  Future<void> _cargarComparativas() async {
    try {
      final semanal = await _api.getHistorico(periodo: 'semanal');
      if (!mounted) {
        return;
      }
      setState(() {
        _semanaAnterior = semanal.isEmpty ? null : semanal.first;
      });
    } catch (_) {
      // Sin histórico semanal se oculta la comparativa.
    }

    try {
      final mensual = await _api.getHistorico(periodo: 'mensual');
      if (!mounted) {
        return;
      }
      setState(() {
        _mesAnterior = mensual.isEmpty ? null : mensual.first;
      });
    } catch (_) {
      // Sin histórico mensual se oculta la comparativa.
    }
  }

  Future<void> _manejarSesionExpirada() async {
    if (_saliendo) {
      return;
    }
    setState(() => _saliendo = true);
    await ApiConfig.clearSession();
    if (!mounted) {
      return;
    }
    Navigator.of(context).pushAndRemoveUntil(
      LoginScreen.route(mensaje: 'Tu sesión expiró. Inicia sesión de nuevo.'),
      (route) => false,
    );
  }

  void _snack(String mensaje) {
    if (!mounted) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(AppSettings.traducirLibre(mensaje))),
      );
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
              final desktop = constraints.maxWidth >= 900;
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  desktop ? 24 : 14,
                  14,
                  desktop ? 24 : 14,
                  desktop ? 20 : 14,
                ),
                child: Column(
                  children: [
                    _buildEncabezado(desktop: desktop),
                    SizedBox(height: desktop ? 16 : 12),
                    Expanded(child: _buildCuerpo(desktop: desktop)),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildEncabezado({required bool desktop}) {
    final titulo = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Ganancias y Cortes',
          style: TextStyle(
            fontSize: desktop ? 28 : 23,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.6,
            shadows: _sombraTexto,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Resumen de ventas de $_tienda',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: desktop ? 13.5 : 12,
            color: AppColors.cautiousBlue.withValues(alpha: 0.72),
          ),
        ),
      ],
    );

    final volver = SizedBox(
      width: double.infinity,
      height: 56,
      child: GlassButton(
        label: 'Volver a la Tienda',
        icon: Icons.arrow_back_rounded,
        onPressed: () => Navigator.of(context).pop(),
      ),
    );

    final refrescar = GlassIconButton(
      icon: Icons.refresh_rounded,
      size: 48,
      iconSize: 22,
      tooltip: 'Actualizar cortes',
      onPressed: _refrescando ? null : () => _cargar(silencioso: true),
    );

    if (desktop) {
      return GlassContainer(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        borderRadius: 20,
        child: Row(
          children: [
            SizedBox(width: 290, child: volver),
            const SizedBox(width: 16),
            Expanded(child: titulo),
            const SizedBox(width: 12),
            refrescar,
          ],
        ),
      );
    }

    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 20,
      child: Column(
        children: [
          volver,
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: titulo),
              const SizedBox(width: 10),
              refrescar,
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCuerpo({required bool desktop}) {
    if (_cargando && _resumen == null) {
      return const GlassLoading(message: 'Cargando ganancias y cortes...');
    }

    if (_error != null && _resumen == null) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudieron cargar los cortes',
        message: _error!,
        action: SizedBox(
          width: 200,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: () => _cargar(),
          ),
        ),
      );
    }

    final resumen = _resumen;
    if (resumen == null) {
      return const GlassLoading(message: 'Preparando el resumen...');
    }

    return RefreshIndicator(
      onRefresh: () => _cargar(silencioso: true),
      color: AppTheme.accent,
      backgroundColor: AppTheme.deepSurface,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_refrescando)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: const LinearProgressIndicator(minHeight: 2),
                    ),
                  ),
                _buildTarjetas(resumen),
                const SizedBox(height: 14),
                _buildSemana(resumen.semanaActual, desktop: desktop),
                const SizedBox(height: 14),
                _buildCuentasRecientes(resumen.ultimasCuentas),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTarjetas(ResumenReportes resumen) {
    final tarjetas = <Widget>[
      _TarjetaCorte(
        icon: Icons.today_rounded,
        titulo: 'Vendido Hoy',
        total: resumen.hoy.totalDinero,
        detalle: resumen.hoy.vacio
            ? 'Aún no hay ventas registradas hoy'
            : '${resumen.hoy.numeroVentas} '
                  '${_plural(resumen.hoy.numeroVentas, 'cuenta cobrada', 'cuentas cobradas')} · '
                  '${resumen.hoy.productosVendidos} '
                  '${_plural(resumen.hoy.productosVendidos, 'producto', 'productos')}',
        color: AppTheme.accent,
        comparativa: null,
      ),
      _TarjetaCorte(
        icon: Icons.calendar_view_week_rounded,
        titulo: 'Total de la Semana',
        total: resumen.semanaActual.totalDinero,
        detalle: resumen.semanaActual.vacio
            ? 'Aún no hay ventas registradas esta semana'
            : '${resumen.semanaActual.numeroVentas} '
                  '${_plural(resumen.semanaActual.numeroVentas, 'venta', 'ventas')} · '
                  '${resumen.semanaActual.productosVendidos} '
                  '${_plural(resumen.semanaActual.productosVendidos, 'producto', 'productos')}',
        color: AppTheme.accentBlue,
        comparativa: _textoComparativa('Semana anterior', _semanaAnterior),
      ),
      _TarjetaCorte(
        icon: Icons.calendar_month_rounded,
        titulo: 'Total del Mes',
        total: resumen.mesActual.totalDinero,
        detalle: resumen.mesActual.vacio
            ? 'Aún no hay ventas registradas este mes'
            : '${resumen.mesActual.numeroVentas} '
                  '${_plural(resumen.mesActual.numeroVentas, 'venta', 'ventas')} · '
                  '${resumen.mesActual.productosVendidos} '
                  '${_plural(resumen.mesActual.productosVendidos, 'producto', 'productos')}',
        color: AppTheme.success,
        comparativa: _textoComparativa('Mes anterior', _mesAnterior),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 760) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < tarjetas.length; i++) ...[
                  if (i > 0) const SizedBox(width: 14),
                  Expanded(child: tarjetas[i]),
                ],
              ],
            ),
          );
        }
        return Column(
          children: [
            for (var i = 0; i < tarjetas.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              tarjetas[i],
            ],
          ],
        );
      },
    );
  }

  Widget _buildSemana(SemanaResumen semana, {required bool desktop}) {
    var maximo = 0.0;
    for (final dia in semana.desglosePorDia) {
      if (dia.total > maximo) {
        maximo = dia.total;
      }
    }

    return GlassContainer(
      padding: EdgeInsets.all(desktop ? 20 : 16),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GlassIcon(
                icon: Icons.bar_chart_rounded,
                size: 44,
                iconSize: 22,
                color: AppTheme.accentBlue,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Desglose de la Semana',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        shadows: _sombraTexto,
                      ),
                    ),
                    Text(
                      semana.vacio
                          ? 'Aún no hay ventas registradas esta semana'
                          : 'Lunes a domingo · ${formatMoney(semana.totalDinero)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.68),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < semana.desglosePorDia.length; i++) ...[
            _BarraDia(
              dia: semana.desglosePorDia[i],
              maximo: maximo,
              esHoy: _esHoy(semana.desglosePorDia[i]),
              compacto: !desktop,
            ),
            if (i < semana.desglosePorDia.length - 1)
              const SizedBox(height: 11),
          ],
        ],
      ),
    );
  }

  Widget _buildCuentasRecientes(List<CuentaReciente> cuentas) {
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              GlassIcon(
                icon: Icons.receipt_long_rounded,
                size: 44,
                iconSize: 22,
                color: AppTheme.accent,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Historial de Cuentas Cobradas',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        shadows: _sombraTexto,
                      ),
                    ),
                    Text(
                      cuentas.isEmpty
                          ? 'Aquí aparecerán tus tickets recientes'
                          : 'Toca una cuenta para ver el detalle de los productos',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.cautiousBlue.withValues(alpha: 0.68),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GlassChip(
                label: '${cuentas.length}',
                icon: Icons.receipt_outlined,
                color: AppTheme.accent,
                textColor: AppTheme.accent,
                fontSize: 12.5,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (cuentas.isEmpty)
            const GlassEmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'Aún no hay cuentas cobradas',
              message:
                  'Cuando cobres tu primera venta aparecerá aquí con su '
                  'detalle completo.',
            )
          else
            for (var i = 0; i < cuentas.length; i++) ...[
              _CuentaTile(
                cuenta: cuentas[i],
                onTap: () => _abrirDetalle(cuentas[i]),
              ),
              if (i < cuentas.length - 1) const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }

  Future<void> _abrirDetalle(CuentaReciente cuenta) async {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.68),
      builder: (dialogContext) => GlassThemeScope(
        theme: _theme,
        child: Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 16,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 620,
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.9,
            ),
            child: GlassContainer(
              padding: const EdgeInsets.all(18),
              borderRadius: 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      GlassIcon(
                        icon: Icons.receipt_long_rounded,
                        size: 48,
                        iconSize: 24,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Cuenta ${cuenta.folio}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                shadows: _sombraTexto,
                              ),
                            ),
                            Text(
                              '${cuenta.diaStr} · ${cuenta.hora}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppColors.cautiousBlue.withValues(
                                  alpha: 0.70,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: 'Cerrar detalle',
                        onPressed: () => Navigator.of(dialogContext).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Divider(
                    color: AppColors.cautiousBlue.withValues(alpha: 0.14),
                    height: 1,
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: cuenta.items.isEmpty
                        ? const GlassEmptyState(
                            icon: Icons.inventory_2_outlined,
                            title: 'Sin productos',
                            message:
                                'Esta cuenta no tiene el detalle de productos.',
                          )
                        : ListView.separated(
                            itemCount: cuenta.items.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 7),
                            itemBuilder: (context, index) {
                              final item = cuenta.items[index];
                              return _ItemDetalle(item: item);
                            },
                          ),
                  ),
                  const SizedBox(height: 12),
                  Divider(
                    color: AppColors.cautiousBlue.withValues(alpha: 0.14),
                    height: 1,
                  ),
                  const SizedBox(height: 12),
                  _LineaDetalle(
                    etiqueta: 'TOTAL COBRADO',
                    valor: formatMoney(cuenta.total),
                    destacada: true,
                  ),
                  const SizedBox(height: 6),
                  _LineaDetalle(
                    etiqueta: 'Efectivo recibido',
                    valor: formatMoney(cuenta.montoRecibido),
                  ),
                  const SizedBox(height: 4),
                  _LineaDetalle(
                    etiqueta: 'Cambio',
                    valor: formatMoney(cuenta.cambio),
                    color: cuenta.cambio > 0
                        ? AppTheme.success
                        : AppColors.cautiousBlue,
                  ),
                  const SizedBox(height: 14),
                  GlassButton(
                    label: 'Cerrar',
                    icon: Icons.close_rounded,
                    onPressed: () => Navigator.of(dialogContext).pop(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _textoComparativa(String etiqueta, HistoricoItem? item) {
    if (item == null) {
      return null;
    }
    return '$etiqueta (${item.etiqueta}): ${formatMoney(item.totalDinero)}';
  }

  bool _esHoy(DesgloseDia dia) {
    final fecha = dia.fechaLocal;
    if (fecha == null) {
      return false;
    }
    final ahora = DateTime.now();
    return fecha.year == ahora.year &&
        fecha.month == ahora.month &&
        fecha.day == ahora.day;
  }

  String _plural(int cantidad, String singular, String plural) {
    return cantidad == 1 ? singular : plural;
  }
}

class _TarjetaCorte extends StatelessWidget {
  const _TarjetaCorte({
    required this.icon,
    required this.titulo,
    required this.total,
    required this.detalle,
    required this.color,
    this.comparativa,
  });

  final IconData icon;
  final String titulo;
  final double total;
  final String detalle;
  final Color color;
  final String? comparativa;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 20,
      borderColor: color.withValues(alpha: 0.38),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          color.withValues(alpha: 0.16),
          AppTheme.deepSurface.withValues(alpha: 0.22),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              GlassIcon(icon: icon, size: 44, iconSize: 22, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  titulo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    shadows: _ReportesDashboardScreenState._sombraTexto,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatMoney(total),
              style: const TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w800,
                height: 1,
                letterSpacing: -1.0,
                shadows: _ReportesDashboardScreenState._sombraTexto,
              ),
            ),
          ),
          const SizedBox(height: 9),
          Text(
            detalle,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.35,
              color: AppColors.cautiousBlue.withValues(alpha: 0.78),
            ),
          ),
          if (comparativa != null) ...[
            const SizedBox(height: 8),
            Text(
              comparativa!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BarraDia extends StatelessWidget {
  const _BarraDia({
    required this.dia,
    required this.maximo,
    required this.esHoy,
    required this.compacto,
  });

  final DesgloseDia dia;
  final double maximo;
  final bool esHoy;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final proporcion = maximo <= 0 ? 0.0 : (dia.total / maximo).clamp(0.0, 1.0);
    final color = esHoy ? AppTheme.success : AppTheme.accentBlue;

    return Row(
      children: [
        SizedBox(
          width: compacto ? 82 : 108,
          child: Text(
            dia.diaNombre,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compacto ? 14.5 : 16.5,
              fontWeight: esHoy ? FontWeight.w800 : FontWeight.w600,
              color: esHoy ? AppTheme.success : AppColors.cautiousBlue,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              height: 14,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: AppColors.cautiousBlue.withValues(alpha: 0.08),
                  ),
                  TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: proporcion),
                    duration: const Duration(milliseconds: 650),
                    curve: Curves.easeOutCubic,
                    builder: (context, valor, _) {
                      return FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: valor,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                color.withValues(alpha: 0.92),
                                AppTheme.accent.withValues(alpha: 0.92),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: color.withValues(alpha: 0.35),
                                blurRadius: 10,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: compacto ? 104 : 120,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              formatMoney(dia.total),
              style: TextStyle(
                fontSize: compacto ? 15.5 : 18,
                fontWeight: FontWeight.w800,
                color: dia.total > 0
                    ? AppColors.cautiousBlue
                    : AppColors.cautiousBlue.withValues(alpha: 0.48),
                shadows: const [
                  Shadow(
                    color: Color(0x66000000),
                    blurRadius: 8,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CuentaTile extends StatelessWidget {
  const _CuentaTile({required this.cuenta, required this.onTap});

  final CuentaReciente cuenta;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      borderRadius: 14,
      showShadow: false,
      child: Row(
        children: [
          GlassIcon(
            icon: Icons.receipt_long_rounded,
            size: 42,
            iconSize: 20,
            color: AppTheme.accent,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  cuenta.folio,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${cuenta.hora} · ${cuenta.unidades} '
                  '${cuenta.unidades == 1 ? 'artículo' : 'artículos'}'
                  '${(cuenta.creadoPor ?? '').isEmpty ? '' : ' · Cobró: ${cuenta.creadoPor}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.cautiousBlue.withValues(alpha: 0.66),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(cuenta.total),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.chevron_right_rounded,
            size: 22,
            color: AppColors.cautiousBlue.withValues(alpha: 0.55),
          ),
        ],
      ),
    );
  }
}

class _ItemDetalle extends StatelessWidget {
  const _ItemDetalle({required this.item});

  final VentaItemDetalle item;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 12,
      showShadow: false,
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppTheme.accentBlue.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: AppTheme.accentBlue.withValues(alpha: 0.30),
              ),
            ),
            child: Text(
              '${item.cantidad}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppTheme.accentBlue,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.nombre,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.cantidad} × ${formatMoney(item.precioUnitario)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.cautiousBlue.withValues(alpha: 0.62),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(item.subtotal),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _LineaDetalle extends StatelessWidget {
  const _LineaDetalle({
    required this.etiqueta,
    required this.valor,
    this.destacada = false,
    this.color = AppColors.cautiousBlue,
  });

  final String etiqueta;
  final String valor;
  final bool destacada;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Text(
            etiqueta,
            style: TextStyle(
              fontSize: destacada ? 12 : 13,
              fontWeight: FontWeight.w700,
              letterSpacing: destacada ? 0.9 : 0,
              color: AppColors.cautiousBlue.withValues(alpha: 0.68),
            ),
          ),
        ),
        Text(
          valor,
          style: TextStyle(
            fontSize: destacada ? 24 : 15.5,
            fontWeight: FontWeight.w800,
            color: color,
            height: 1.1,
          ),
        ),
      ],
    );
  }
}
