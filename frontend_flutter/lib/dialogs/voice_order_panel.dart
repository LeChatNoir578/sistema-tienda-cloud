import 'package:flutter/material.dart';

import '../models/producto.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/voice_order_parser.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/voice_record_button.dart';

/// Dictado de voz para armar la cuenta.
///
/// Al terminar de hablar (silencio o botón Detener) el texto se interpreta y:
/// - las coincidencias claras se agregan solas a la cuenta,
/// - los términos ambiguos muestran sugerencias táctiles,
/// - lo desconocido se ofrece para alta rápida o monto manual.
class VoiceOrderPanel extends StatefulWidget {
  const VoiceOrderPanel({
    super.key,
    required this.productos,
    required this.onAgregar,
    required this.onMontoManual,
    required this.onCrearProducto,
    required this.api,
    this.onBuscarEnLinea,
  });

  final List<Producto> productos;
  final void Function(List<VoiceCartItem> items) onAgregar;
  final void Function(String texto) onMontoManual;
  final Future<bool> Function(String texto) onCrearProducto;

  /// Cliente para transcribir el audio en el backend.
  final ApiService api;

  /// Búsqueda de respaldo cuando el catálogo local no lo tiene (opcional).
  final Future<Producto?> Function(String query)? onBuscarEnLinea;

  @override
  State<VoiceOrderPanel> createState() => _VoiceOrderPanelState();
}

class _VoiceOrderPanelState extends State<VoiceOrderPanel> {
  String _transcripcion = '';
  String _estado = 'inactivo';
  List<SugerenciaVoz> _sugerencias = <SugerenciaVoz>[];
  List<VoiceUnmatched> _faltantes = <VoiceUnmatched>[];
  final Map<String, int> _cantidades = <String, int>{};

  String get _estadoTexto => switch (_estado) {
    'escuchando' => 'Escuchando... (se detiene solo cuando termines)',
    'procesando' => 'Procesando voz...',
    'agregado' => 'Agregado a la cuenta',
    'ambiguo' => 'Elige una opción abajo',
    _ => 'Di los productos y cantidades',
  };

  Color get _estadoColor => switch (_estado) {
    'escuchando' => AppTheme.sand,
    'procesando' => AppTheme.amber,
    'agregado' => AppTheme.success,
    'ambiguo' => AppTheme.amber,
    _ => AppTheme.mint,
  };

  void _onEstado(String estado) {
    if (!mounted) return;
    if (estado == 'inactivo') {
      if (_estado == 'procesando') {
        setState(() => _estado = 'inactivo');
      }
      return;
    }
    setState(() => _estado = estado);
  }

  void _procesar(String texto) {
    if (texto.trim().isEmpty) return;
    final resolucion = resolverDictadoVoz(texto, widget.productos);

    if (resolucion.agregar.isNotEmpty) {
      widget.onAgregar(resolucion.agregar);
    }
    setState(() {
      _transcripcion = texto;
      _sugerencias = resolucion.sugerencias;
      _faltantes = resolucion.noEncontrados;
      _cantidades.clear();
      for (final s in resolucion.sugerencias) {
        _cantidades[s.consulta] = s.cantidad;
      }
      _estado = resolucion.sugerencias.isNotEmpty
          ? 'ambiguo'
          : (resolucion.agregar.isNotEmpty ? 'agregado' : 'inactivo');
    });
    _resolverEnLinea();
  }

  /// Lo que no está en el catálogo local se intenta buscar en el servidor.
  Future<void> _resolverEnLinea() async {
    final buscar = widget.onBuscarEnLinea;
    if (buscar == null) return;
    for (final faltante in _faltantes.toList()) {
      try {
        final producto = await buscar(faltante.texto);
        if (!mounted) return;
        if (producto == null) continue;
        widget.onAgregar([
          VoiceCartItem(producto: producto, cantidad: faltante.cantidad),
        ]);
        setState(() => _faltantes.remove(faltante));
      } catch (_) {
        // Sin conexión: queda como no encontrado.
      }
    }
  }

  void _agregarSugerencia(SugerenciaVoz sugerencia, Producto producto) {
    final cantidad = _cantidades[sugerencia.consulta] ?? sugerencia.cantidad;
    widget.onAgregar([
      VoiceCartItem(producto: producto, cantidad: cantidad),
    ]);
    setState(() => _sugerencias.remove(sugerencia));
  }

  void _ajustarSugerencia(SugerenciaVoz sugerencia, int delta) {
    final actual = _cantidades[sugerencia.consulta] ?? sugerencia.cantidad;
    final nuevo = actual + delta;
    if (nuevo < 1) return;
    setState(() => _cantidades[sugerencia.consulta] = nuevo);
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
              VoiceRecordButton(
                api: widget.api,
                onEstado: _onEstado,
                onText: _procesar,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Dictar productos',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: _estadoColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            _estadoTexto,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: _estadoColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_transcripcion.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xCC1C3D42),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.glassBorder),
              ),
              child: Text(
                _transcripcion,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppTheme.ivory,
                ),
              ),
            ),
          ],
          if (_sugerencias.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final sugerencia in _sugerencias) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '¿Cuál es “${sugerencia.consulta}”?',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  GlassIconButton(
                    icon: Icons.remove_rounded,
                    size: 30,
                    iconSize: 15,
                    tooltip: 'Menos',
                    onPressed: () => _ajustarSugerencia(sugerencia, -1),
                  ),
                  SizedBox(
                    width: 24,
                    child: Text(
                      '${_cantidades[sugerencia.consulta] ?? sugerencia.cantidad}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  GlassIconButton(
                    icon: Icons.add_rounded,
                    size: 30,
                    iconSize: 15,
                    tooltip: 'Más',
                    onPressed: () => _ajustarSugerencia(sugerencia, 1),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              for (final opcion in sugerencia.opciones)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _OpcionSugerida(
                    producto: opcion,
                    onTap: () => _agregarSugerencia(sugerencia, opcion),
                  ),
                ),
            ],
          ],
          for (final faltante in _faltantes)
            _FilaNoEncontrada(
              faltante: faltante,
              onMonto: () => widget.onMontoManual(faltante.texto),
              onCrear: () async {
                final creado = await widget.onCrearProducto(faltante.texto);
                if (creado && mounted) {
                  setState(() => _faltantes.remove(faltante));
                }
              },
            ),
        ],
      ),
    );
  }
}

/// Tarjeta táctil (≥48 px) de un producto sugerido.
class _OpcionSugerida extends StatelessWidget {
  const _OpcionSugerida({required this.producto, required this.onTap});

  final Producto producto;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final specs = producto.especificacionesTexto;
    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      borderRadius: 12,
      blur: 0,
      showShadow: false,
      borderColor: AppTheme.glassBorder,
      gradient: const LinearGradient(
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.add_circle_outline_rounded,
            size: 20,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  producto.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  specs.isEmpty ? producto.categoria : specs,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppTheme.mint,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            formatMoney(producto.precioVenta),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppTheme.sand,
            ),
          ),
        ],
      ),
    );
  }
}

class _FilaNoEncontrada extends StatelessWidget {
  const _FilaNoEncontrada({
    required this.faltante,
    required this.onMonto,
    required this.onCrear,
  });

  final VoiceUnmatched faltante;
  final VoidCallback onMonto;
  final VoidCallback onCrear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: AppTheme.amber.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.amber.withValues(alpha: 0.40)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'No encontrado: ${faltante.cantidad} × ${faltante.texto}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.ivory,
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: 'Monto manual',
                    fontSize: 11.5,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    onPressed: onMonto,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: GlassButton(
                    label: 'Crear producto',
                    fontSize: 11.5,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    onPressed: onCrear,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
