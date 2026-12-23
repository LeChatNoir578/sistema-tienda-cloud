import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/whatsapp.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Estado del plan, beneficios y contacto para activarlo por WhatsApp.
class PlanSuscripcionDialog extends StatefulWidget {
  const PlanSuscripcionDialog({super.key, this.api});

  /// Si se indica, refresca el estado real de la tienda al abrir.
  final ApiService? api;

  static Future<void> show(BuildContext context, {ApiService? api}) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => PlanSuscripcionDialog(api: api),
    );
  }

  @override
  State<PlanSuscripcionDialog> createState() => _PlanSuscripcionDialogState();
}

class _PlanSuscripcionDialogState extends State<PlanSuscripcionDialog> {
  bool _cargando = false;

  @override
  void initState() {
    super.initState();
    _refrescar();
  }

  Future<void> _refrescar() async {
    final api = widget.api;
    if (api == null) return;
    setState(() => _cargando = true);
    try {
      final data = await api.getStoreSettings();
      await ApiConfig.actualizarSuscripcion(data);
    } catch (_) {
      // Sin conexión se muestra el último estado guardado.
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  String get _estadoTitulo => switch (ApiConfig.subscriptionStatus) {
    'trial' =>
      'Prueba gratuita: ${ApiConfig.subscriptionRecordCount.clamp(0, ApiConfig.freeItemLimit)}/${ApiConfig.freeItemLimit} registros',
    'active' =>
      ApiConfig.subscriptionExpiresAt == null
          ? 'Plan Pro activo'
          : 'Plan Pro activo hasta ${formatDate(ApiConfig.subscriptionExpiresAt)}',
    'expired' => 'Plan vencido · Solo lectura',
    _ => 'Plan vitalicio · acceso ilimitado',
  };

  String get _estadoDetalle => switch (ApiConfig.subscriptionStatus) {
    'trial' =>
      ApiConfig.registrosRestantes == 1
          ? 'Te queda 1 registro gratis.'
          : 'Te quedan ${ApiConfig.registrosRestantes} registros gratis.',
    'active' => 'Tus registros y funciones Pro están disponibles.',
    'expired' =>
      'Tus datos están seguros. Renueva para seguir editando y cobrando.',
    _ => 'Tu negocio no tiene límite de registros.',
  };

  Color get _colorEstado => switch (ApiConfig.subscriptionStatus) {
    'expired' => AppTheme.danger,
    'trial' => AppTheme.acentoHardware,
    'active' => AppTheme.acentoLivestock,
    _ => AppTheme.sand,
  };

  Future<void> _whatsapp() async {
    final negocio = ApiConfig.nombreVisible;
    final tienda = ApiConfig.storeId ?? 'sin id';
    final mensaje =
        'Hola, quiero activar o renovar el plan de MaLife para '
        '"$negocio" (store_id: $tienda).';
    final abierto = abrirWhatsApp(mensaje);
    if (!abierto && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppSettings.traducirLibre(
              'No se pudo abrir WhatsApp en este dispositivo.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentActual;
    final sobreAcento = AppTheme.onAccentActual;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 500,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: SingleChildScrollView(
          child: GlassContainer(
            padding: const EdgeInsets.all(18),
            borderRadius: 24,
            blur: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.workspace_premium_rounded,
                      size: 24,
                      color: acento,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Plan y Suscripción',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.ivory,
                        ),
                      ),
                    ),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cerrar',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _colorEstado.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _colorEstado.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _cargando
                            ? Icons.hourglass_top_rounded
                            : Icons.verified_outlined,
                        size: 22,
                        color: _colorEstado,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _estadoTitulo,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.ivory,
                              ),
                            ),
                            Text(
                              _estadoDetalle,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppTheme.mint,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'PLAN MENSUAL',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.mint,
                  ),
                ),
                const SizedBox(height: 6),
                for (final beneficio in const [
                  'Registros ilimitados en tu giro',
                  'Burbuja de IA Groq',
                  'Respaldos en la nube',
                  'Soporte por WhatsApp',
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 17,
                          color: acento,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            beneficio,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.ivory,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                GlassButton(
                  label: 'Contactar por WhatsApp para activar',
                  icon: Icons.chat_outlined,
                  filled: true,
                  tint: acento,
                  foreground: sobreAcento,
                  fontSize: 14,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  onPressed: _whatsapp,
                ),
                const SizedBox(height: 6),
                Text(
                  'Incluye el nombre de tu negocio y tu store_id para '
                  'activarlo en un toque desde soporte.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: AppTheme.mint.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
