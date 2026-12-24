import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/whatsapp.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/landscape_background.dart';

/// Número de soporte para activar planes por WhatsApp (código de país
/// 52 + 10 dígitos, sin "+" ni espacios).
const String kNumeroSoporteWhatsApp = '524951037492';

/// Un plan de pago con sus precios por moneda.
class _Plan {
  const _Plan({
    required this.id,
    required this.dias,
    required this.precioMxn,
    required this.precioUsd,
    required this.nombres,
    this.recomendado = false,
  });

  final String id;
  final int dias;
  final int precioMxn;
  final int precioUsd;
  final Map<String, String> nombres;
  final bool recomendado;

  String nombre(String idioma) => nombres[idioma] ?? nombres['es']!;
}

const List<_Plan> _planes = <_Plan>[
  _Plan(
    id: 'mensual',
    dias: 30,
    precioMxn: 99,
    precioUsd: 3,
    nombres: {'es': 'Mensual', 'en': 'Monthly', 'ur': 'ماہانہ'},
  ),
  _Plan(
    id: 'trimestral',
    dias: 90,
    precioMxn: 249,
    precioUsd: 7,
    nombres: {'es': 'Trimestral', 'en': 'Quarterly', 'ur': 'سہ ماہی'},
    recomendado: true,
  ),
  _Plan(
    id: 'anual',
    dias: 365,
    precioMxn: 990,
    precioUsd: 25,
    nombres: {'es': 'Anual', 'en': 'Annual', 'ur': 'سالانہ'},
  ),
];

/// Tarjetita/modal de precios para activar o renovar el plan.
class SubscriptionModal extends StatefulWidget {
  const SubscriptionModal({super.key, this.api, this.onWhatsApp});

  /// Si se indica, refresca el estado real de la tienda al abrir.
  final ApiService? api;

  /// Inyectable en pruebas; en producción abre WhatsApp.
  final void Function(String mensaje)? onWhatsApp;

  static Future<void> show(
    BuildContext context, {
    ApiService? api,
    void Function(String mensaje)? onWhatsApp,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => SubscriptionModal(api: api, onWhatsApp: onWhatsApp),
    );
  }

  @override
  State<SubscriptionModal> createState() => _SubscriptionModalState();
}

class _SubscriptionModalState extends State<SubscriptionModal> {
  _Plan _elegido = _planes[1];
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

  String get _idioma => AppSettings.language;

  /// MXN para español/México; USD para inglés/urdu (salvo región dólar).
  bool get _usarMxn {
    if (_idioma != 'es') return false;
    return AppSettings.currencyCode != 'USD';
  }

  String _precio(_Plan plan) {
    final monto = _usarMxn ? plan.precioMxn : plan.precioUsd;
    return '\$$monto ${_usarMxn ? 'MXN' : 'USD'}';
  }

  String get _titulo => ApiConfig.subscriptionStatus == 'expired'
      ? 'Renueva tu plan'
      : 'Activa tu cuenta de MaLife';

  String get _subtitulo => switch (ApiConfig.subscriptionStatus) {
    'preview' => 'Estás explorando MaLife sin costo.',
    'expired' => 'Tu plan venció. Tus datos están seguros.',
    'active' => 'Tu plan Pro está activo.',
    _ => 'Acceso ilimitado de por vida.',
  };

  String _giro() {
    final modo = ApiConfig.effectiveBusinessMode;
    return switch ((_idioma, modo)) {
      ('en', 'food') => 'Food',
      ('en', 'livestock') => 'Livestock',
      ('en', 'hardware') => 'Hardware',
      ('en', _) => 'Store',
      ('ur', 'food') => 'کھانا',
      ('ur', 'livestock') => 'مویشی',
      ('ur', 'hardware') => 'ہارڈ ویئر',
      ('ur', _) => 'اسٹور',
      (_, 'food') => 'Comida',
      (_, 'livestock') => 'Ganado',
      (_, 'hardware') => 'Ferretería',
      _ => 'Tienda',
    };
  }

  String get _mensajeWhatsApp {
    final plan = _elegido.nombre(_idioma);
    final negocio = (ApiConfig.tienda ?? 'Mi negocio').trim();
    final giro = _giro();
    final tienda = ApiConfig.storeId ?? 'sin id';
    return switch (_idioma) {
      'en' =>
        'Hello, I want to activate the $plan plan in MaLife for my '
            'business $negocio ($giro). ID: $tienda',
      'ur' =>
        'سلام، میں اپنے کاروبار $negocio ($giro) کے لیے MaLife میں '
            '$plan پلان فعال کرنا چاہتا ہوں۔ آئی ڈی: $tienda',
      _ =>
        'Hola, quiero activar el plan $plan en MaLife para mi negocio '
            '$negocio ($giro). ID: $tienda',
    };
  }

  void _whatsapp() {
    final mensaje = _mensajeWhatsApp;
    if (widget.onWhatsApp != null) {
      widget.onWhatsApp!(mensaje);
      return;
    }
    final abierto = abrirWhatsApp(mensaje, telefono: kNumeroSoporteWhatsApp);
    if (!abierto && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir WhatsApp en este dispositivo.'),
        ),
      );
    }
  }

  int _ahorro(_Plan plan) {
    if (!plan.recomendado) return 0;
    final mensual = _usarMxn
        ? _planes.first.precioMxn
        : _planes.first.precioUsd;
    final precio = _usarMxn ? plan.precioMxn : plan.precioUsd;
    final base = mensual * 3;
    if (base <= 0) return 0;
    return ((1 - precio / base) * 100).round();
  }

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.accentActual;
    final sobreAcento = AppTheme.onAccentActual;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 22),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: MediaQuery.sizeOf(context).height * 0.94,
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
                      _cargando
                          ? Icons.hourglass_top_rounded
                          : Icons.workspace_premium_rounded,
                      size: 24,
                      color: acento,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _titulo,
                        style: const TextStyle(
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
                Text(
                  _subtitulo,
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final beneficio in const [
                      'Registros ilimitados',
                      'Burbuja de IA por voz',
                      'Empleados separados',
                      'Modo offline',
                      'Reportes',
                    ])
                      GlassChip(
                        label: beneficio,
                        icon: Icons.check_rounded,
                        color: acento,
                        textColor: AppTheme.ivory,
                        fontSize: 10,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < _planes.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      Expanded(
                        child: _PlanCard(
                          plan: _planes[i],
                          precio: _precio(_planes[i]),
                          seleccionado: _elegido.id == _planes[i].id,
                          ahorro: _ahorro(_planes[i]),
                          acento: acento,
                          onTap: () => setState(() => _elegido = _planes[i]),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                GlassButton(
                  label: 'Activar por WhatsApp',
                  icon: Icons.chat_outlined,
                  filled: true,
                  tint: acento,
                  foreground: sobreAcento,
                  fontSize: 15,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  onPressed: _whatsapp,
                ),
                const SizedBox(height: 5),
                Text(
                  'Se abrirá WhatsApp con tu plan, negocio y store_id ya '
                  'escritos para que soporte lo active.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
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

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.precio,
    required this.seleccionado,
    required this.ahorro,
    required this.acento,
    required this.onTap,
  });

  final _Plan plan;
  final String precio;
  final bool seleccionado;
  final int ahorro;
  final Color acento;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final idioma = AppSettings.language;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 104,
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
          decoration: BoxDecoration(
            color: seleccionado
                ? acento.withValues(alpha: 0.16)
                : AppTheme.velvetSurface.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: seleccionado ? acento : AppTheme.glassBorder,
              width: seleccionado ? 2 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (plan.recomendado)
                Text(
                  idioma == 'en'
                      ? 'BEST'
                      : idioma == 'ur'
                      ? 'بہترین'
                      : 'RECOMENDADO',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 7.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: acento,
                  ),
                ),
              Text(
                plan.nombre(idioma),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.ivory,
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  precio,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: acento,
                  ),
                ),
              ),
              Text(
                '${plan.dias} días',
                style: const TextStyle(fontSize: 8.5, color: AppTheme.mint),
              ),
              if (ahorro > 0)
                Text(
                  idioma == 'en'
                      ? 'Save $ahorro%'
                      : idioma == 'ur'
                      ? '$ahorro% بچت'
                      : 'Ahorra $ahorro%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    color: acento,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
