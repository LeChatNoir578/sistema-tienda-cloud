import 'dart:async';

import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../services/api_service.dart';
import '../services/offline_queue.dart';
import '../widgets/curved_lines_loader.dart';
import 'admin_screen.dart';
import 'dashboard_screen.dart';
import 'food_screen.dart';
import 'hardware_screen.dart';
import 'rancho_screen.dart';
import 'login_screen.dart';

/// Pantalla de arranque: se muestra mientras el servidor despierta.
///
/// Integra el modo offline: si hay sesión previa (o movimientos en cola) se
/// puede entrar de inmediato y el servidor sigue despertando en segundo plano.
class WakeUpScreen extends StatefulWidget {
  const WakeUpScreen({
    super.key,
    this.api,
    this.totalEspera = const Duration(seconds: 65),
    this.intervaloReintento = const Duration(seconds: 4),
    this.mostrarOfflineDesde = const Duration(seconds: 5),
    this.transicion = const Duration(milliseconds: 250),
  });

  /// Cliente inyectable para pruebas.
  final ApiService? api;

  /// Tiempo máximo total esperando al servidor.
  final Duration totalEspera;

  /// Pausa entre intentos silenciosos.
  final Duration intervaloReintento;

  /// A partir de cuándo se ofrece "Entrar sin conexión".
  final Duration mostrarOfflineDesde;

  /// Duración del fundido de salida.
  final Duration transicion;

  @override
  State<WakeUpScreen> createState() => _WakeUpScreenState();
}

class _WakeUpScreenState extends State<WakeUpScreen> {
  late final ApiService _api;
  int _segundos = 0;

  Timer? _tick;
  Timer? _reintento;
  bool _listo = false;
  bool _agotado = false;
  bool _saliendo = false;

  bool get _puedeEntrarOffline =>
      ApiConfig.isAuthenticated || OfflineQueue.instance.pendientes.value > 0;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    unawaited(OfflineQueue.instance.init(_api));
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _segundos += 1);
      }
    });
    unawaited(_intentarDespertar());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _reintento?.cancel();
    _api.dispose();
    super.dispose();
  }

  /// Reintenta en silencio hasta que el servidor responda o se agote el tiempo.
  Future<void> _intentarDespertar() async {
    if (_listo || _agotado) {
      return;
    }
    try {
      await _api.verificarSalud();
      if (!mounted) {
        return;
      }
      await _continuar();
    } on ApiException {
      _programarReintento();
    } catch (_) {
      _programarReintento();
    }
  }

  void _programarReintento() {
    if (!mounted || _listo) {
      return;
    }
    if (_segundos >= widget.totalEspera.inSeconds) {
      setState(() => _agotado = true);
      _tick?.cancel();
      return;
    }
    _reintento?.cancel();
    _reintento = Timer(widget.intervaloReintento, () {
      unawaited(_intentarDespertar());
    });
  }

  /// Sale a la app con un fundido suave de 250 ms.
  Future<void> _continuar() async {
    if (_listo) {
      return;
    }
    _listo = true;
    _tick?.cancel();
    _reintento?.cancel();

    // El modo real del backend manda sobre cualquier caché vieja.
    if (ApiConfig.isAuthenticated && ApiConfig.role != 'superadmin') {
      try {
        final settings = await _api.getStoreSettings();
        await ApiConfig.setBusinessMode(
          (settings['business_mode'] ?? 'retail').toString(),
        );
        await ApiConfig.actualizarSuscripcion(settings);
        await AppSettings.aplicarDelServidor(settings);
      } catch (_) {
        // Sin conexión se conserva el modo guardado.
      }
    }

    // Sube en segundo plano lo que quedó pendiente del modo offline.
    unawaited(OfflineQueue.instance.sync(_api));

    if (!mounted) {
      return;
    }
    setState(() => _saliendo = true);
    await Future<void>.delayed(widget.transicion);
    if (!mounted) {
      return;
    }
    _irAlDestino();
  }

  void _irAlDestino() {
    final Route<void> destino;
    if (!ApiConfig.isAuthenticated) {
      destino = LoginScreen.route();
    } else if (ApiConfig.role == 'superadmin') {
      destino = AdminScreen.route();
    } else {
      destino = switch (ApiConfig.businessMode) {
        'food' => FoodScreen.route(),
        'livestock' => RanchoScreen.route(),
        'hardware' => HardwareScreen.route(),
        _ => DashboardScreen.route(),
      };
    }
    Navigator.of(context).pushReplacement(destino);
  }

  /// Acceso inmediato con los datos locales (modo offline).
  void _entrarSinConexion() {
    if (_listo) {
      return;
    }
    _listo = true;
    _tick?.cancel();
    _reintento?.cancel();
    _irAlDestino();
  }

  void _reintentar() {
    setState(() {
      _agotado = false;
      _segundos = 0;
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _segundos += 1);
      }
    });
    unawaited(_intentarDespertar());
  }

  String get _mensaje {
    if (_agotado) {
      return AppSettings.t('sin_conexion_servidor');
    }
    final s = _segundos;
    if (s < 10) {
      return AppSettings.t('iniciando_sistema');
    }
    if (s < 25) {
      return AppSettings.t('preparando_tienda');
    }
    if (s < 45) {
      return AppSettings.t('conectando_nube');
    }
    return AppSettings.t('un_momento');
  }

  @override
  Widget build(BuildContext context) {
    const dorado = Color(0xFFB08D57);
    final mostrarOffline =
        _segundos >= widget.mostrarOfflineDesde.inSeconds &&
        _puedeEntrarOffline &&
        !_listo;

    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      body: AnimatedOpacity(
        opacity: _saliendo ? 0 : 1,
        duration: widget.transicion,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CurvedLinesLoader(
                    width: 260,
                    height: 150,
                    lineCount: 9,
                  ),
                  const SizedBox(height: 28),
                  Text(
                    'Sistema Tienda',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: dorado,
                    ),
                  ),
                  const SizedBox(height: 10),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      _mensaje,
                      key: ValueKey(_mensaje),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: dorado.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                  if (_agotado) ...[
                    const SizedBox(height: 22),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _BotonSplash(
                          label: AppSettings.t('reintentar'),
                          icon: Icons.refresh_rounded,
                          filled: true,
                          onTap: _reintentar,
                        ),
                        if (_puedeEntrarOffline) ...[
                          const SizedBox(width: 12),
                          _BotonSplash(
                            label: AppSettings.t('entrar_sin_conexion'),
                            icon: Icons.wifi_off_rounded,
                            onTap: _entrarSinConexion,
                          ),
                        ],
                      ],
                    ),
                  ] else if (mostrarOffline) ...[
                    const SizedBox(height: 20),
                    _BotonSplash(
                      label: AppSettings.t('entrar_sin_conexion'),
                      icon: Icons.wifi_off_rounded,
                      onTap: _entrarSinConexion,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BotonSplash extends StatelessWidget {
  const _BotonSplash({
    required this.label,
    required this.icon,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final color = filled ? const Color(0xFFB08D57) : const Color(0xFF1C1C1E);
    final textColor = filled
        ? const Color(0xFF0D0D0D)
        : const Color(0xFFB08D57);
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFB08D57)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: textColor),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
