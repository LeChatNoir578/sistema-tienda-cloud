import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../config/api_config.dart';
import '../config/screen_theme.dart';
import '../models/turno.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../utils/whatsapp.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';

/// Corte del Modo Comida: totales, servicio, meseros y top 5.
class CorteMeserosScreen extends StatefulWidget {
  const CorteMeserosScreen({super.key, this.api, this.onCompartir});

  final ApiService? api;

  /// Inyectable en pruebas; por defecto abre WhatsApp.
  final bool Function(String mensaje)? onCompartir;

  static Route<void> route() => instantRoute<void>(const CorteMeserosScreen());

  @override
  State<CorteMeserosScreen> createState() => _CorteMeserosScreenState();
}

class _CorteMeserosScreenState extends State<CorteMeserosScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;

  String _rango = 'day';
  CorteComida? _corte;
  List<Turno> _turnos = <Turno>[];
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
        _cargando = _corte == null;
        _error = null;
      });
    }
    try {
      final corte = await _api.getCorteComida(rango: _rango);
      List<Turno> turnos = _turnos;
      try {
        turnos = await _api.getTurnos(limite: 5);
      } catch (_) {
        // El corte funciona aunque no se puedan leer los turnos.
      }
      if (!mounted) return;
      setState(() {
        _corte = corte;
        _turnos = turnos;
        _cargando = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar el corte.';
        _cargando = false;
      });
    }
  }

  /// Diferencia de caja del último turno cerrado (si existe).
  double? get _ultimaDiferencia {
    for (final turno in _turnos) {
      if (!turno.abierto && turno.diferencia != null) {
        return turno.diferencia;
      }
    }
    return null;
  }

  String _textoCompartir() {
    final corte = _corte;
    if (corte == null) return '';
    final ahora = DateTime.now();
    final fecha =
        '${ahora.day.toString().padLeft(2, '0')}/'
        '${ahora.month.toString().padLeft(2, '0')}/${ahora.year}';
    final rango = switch (_rango) {
      'week' => 'Semana',
      'month' => 'Mes',
      _ => 'Hoy',
    };
    final diferencia = _ultimaDiferencia;
    final caja = diferencia == null
        ? ''
        : diferencia.abs() < 0.005
        ? 'Caja: cuadra exacto'
        : diferencia > 0
        ? 'Caja: sobran ${formatMoney(diferencia)}'
        : 'Caja: faltan ${formatMoney(-diferencia)}';

    final lineas = <String>[
      '📊 ${ApiConfig.nombreVisible} · Corte de caja · $fecha ($rango)',
      'Total vendido: ${formatMoney(corte.totalVentas)}',
      'Cuentas cerradas: ${corte.cuentas}',
      '',
      '🍽️ Mesas: ${formatMoney(corte.mesas)}',
      '🥡 Para llevar: ${formatMoney(corte.paraLlevar)}',
      '🛵 Domicilio: ${formatMoney(corte.domicilio)}',
      '',
      if (corte.empleados.isNotEmpty) '👤 Por mesero:',
      for (final empleado in corte.empleados)
        '• ${empleado.nombre}: ${formatMoney(empleado.total)} '
            '(${empleado.cuentas} cuentas)',
      if (corte.top.isNotEmpty) '',
      if (corte.top.isNotEmpty) '🔥 Lo más vendido:',
      for (final item in corte.top) '• ${item.cantidad} × ${item.nombre}',
      if (caja.isNotEmpty) '',
      if (caja.isNotEmpty) caja,
    ];
    return lineas.join('\n');
  }

  void _compartir() {
    final mensaje = _textoCompartir();
    if (mensaje.isEmpty) return;
    final enviado = (widget.onCompartir ?? abrirWhatsApp)(mensaje);
    if (!enviado && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir WhatsApp en este dispositivo.'),
        ),
      );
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
                _buildRangos(),
                const SizedBox(height: 10),
                Expanded(child: _buildContenido()),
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
            icon: Icons.insights_rounded,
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
                  'Corte y Meseros',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.ivory,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Ventas por persona, servicio y caja',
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

  Widget _buildRangos() {
    const opciones = [
      ('day', 'Hoy', Icons.today_rounded),
      ('week', 'Semana', Icons.date_range_rounded),
      ('month', 'Mes', Icons.calendar_month_rounded),
    ];
    return Row(
      children: [
        for (final (valor, label, icon) in opciones) ...[
          Expanded(
            child: GlassContainer(
              onTap: () {
                if (_rango == valor) return;
                setState(() => _rango = valor);
                _cargar();
              },
              padding: const EdgeInsets.symmetric(vertical: 11),
              borderRadius: 12,
              blur: 0,
              showShadow: false,
              borderColor: _rango == valor
                  ? AppTheme.sand
                  : AppTheme.glassBorder,
              gradient: LinearGradient(
                colors: _rango == valor
                    ? [AppTheme.sand, AppTheme.sand]
                    : const [Color(0xCC334B51), Color(0xB31F3B40)],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: _rango == valor
                        ? AppTheme.velvetBlack
                        : AppTheme.sand,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: _rango == valor
                            ? AppTheme.velvetBlack
                            : AppTheme.ivory,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (valor != 'month') const SizedBox(width: 8),
        ],
      ],
    );
  }

  Widget _buildContenido() {
    if (_cargando) {
      return const GlassLoading(message: 'Sacando el corte...');
    }
    if (_error != null && _corte == null) {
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

    final corte = _corte!;
    final secciones = <Widget>[
      _buildResumen(corte),
      _buildServicios(corte),
      if (corte.empleados.isNotEmpty) _titulo('VENTAS POR MESERO / CAJERO'),
      for (final empleado in corte.empleados)
        _Fila(
          icon: Icons.person_outline_rounded,
          titulo: empleado.nombre,
          detalle: '${empleado.cuentas} cuentas',
          valor: formatMoney(empleado.total),
        ),
      if (corte.top.isNotEmpty) _titulo('LO MÁS VENDIDO'),
      for (final item in corte.top)
        _Fila(
          icon: Icons.local_fire_department_outlined,
          titulo: item.nombre,
          detalle: '',
          valor: '${item.cantidad} ×',
        ),
      if (corte.totalVentas > 0) _buildCompartir(),
      const SizedBox(height: 24),
    ];

    return ListView.builder(
      key: const PageStorageKey<String>('corte_meseros'),
      addAutomaticKeepAlives: false,
      scrollCacheExtent: const ScrollCacheExtent.pixels(250),
      itemCount: secciones.length,
      itemBuilder: (context, index) => secciones[index],
    );
  }

  Widget _titulo(String texto) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        texto,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: AppTheme.mint.withValues(alpha: 0.85),
        ),
      ),
    );
  }

  Widget _buildResumen(CorteComida corte) {
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      borderRadius: 18,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: const LinearGradient(
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'TOTAL VENDIDO',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
              color: AppTheme.mint,
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatMoney(corte.totalVentas),
              style: const TextStyle(
                fontSize: 40,
                height: 1.05,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
                color: AppTheme.sand,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${corte.cuentas} cuentas cerradas',
            style: const TextStyle(fontSize: 12.5, color: AppTheme.roseMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildServicios(CorteComida corte) {
    Widget pastilla(String label, double valor) {
      return Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xCC334B51),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: Column(
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5, color: AppTheme.mint),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatMoney(valor),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          pastilla('Mesas', corte.mesas),
          pastilla('Para llevar', corte.paraLlevar),
          pastilla('Domicilio', corte.domicilio),
        ],
      ),
    );
  }

  Widget _buildCompartir() {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: GlassButton(
        label: 'Compartir corte por WhatsApp',
        icon: Icons.share_rounded,
        primary: true,
        fontSize: 15,
        padding: const EdgeInsets.symmetric(vertical: 15),
        onPressed: _compartir,
      ),
    );
  }
}

class _Fila extends StatelessWidget {
  const _Fila({
    required this.icon,
    required this.titulo,
    required this.detalle,
    required this.valor,
  });

  final IconData icon;
  final String titulo;
  final String detalle;
  final String valor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xCC334B51),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.glassBorder),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: AppTheme.sand),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    titulo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.ivory,
                    ),
                  ),
                  if (detalle.isNotEmpty)
                    Text(
                      detalle,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.mint,
                      ),
                    ),
                ],
              ),
            ),
            Text(
              valor,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.sand,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
