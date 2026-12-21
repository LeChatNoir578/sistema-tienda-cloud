import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../models/producto.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../utils/voice_input.dart';
import '../utils/voice_order_parser.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';

/// Dictado de voz para armar la cuenta: habla productos y cantidades y el
/// parser local (sin internet) los compara con el catálogo en memoria.
class VoiceOrderPanel extends StatefulWidget {
  const VoiceOrderPanel({
    super.key,
    required this.productos,
    required this.onAgregar,
    required this.onMontoManual,
    required this.onCrearProducto,
    this.onBuscarEnLinea,
  });

  final List<Producto> productos;
  final void Function(List<VoiceCartItem> items) onAgregar;
  final void Function(String texto) onMontoManual;
  final Future<bool> Function(String texto) onCrearProducto;

  /// Búsqueda de respaldo cuando el catálogo local no lo tiene (opcional).
  final Future<Producto?> Function(String query)? onBuscarEnLinea;

  @override
  State<VoiceOrderPanel> createState() => _VoiceOrderPanelState();
}

class _VoiceOrderPanelState extends State<VoiceOrderPanel> {
  late final VoiceInput _voz;
  String _transcripcion = '';
  String? _error;
  bool _escuchando = false;
  VoiceParseResult? _resultado;

  String get _idioma => switch (AppSettings.language) {
    'en' => 'en-US',
    'ur' => 'ur-PK',
    _ => 'es-MX',
  };

  @override
  void initState() {
    super.initState();
    _voz = VoiceInput(
      onTexto: (texto) {
        if (mounted) {
          setState(() => _transcripcion = texto);
        }
      },
      onFinal: (texto) {
        if (mounted) {
          setState(() => _transcripcion = texto);
          _procesar(texto);
        }
      },
      onEnd: () {
        if (mounted) {
          setState(() => _escuchando = false);
        }
      },
      onError: (mensaje) {
        if (mounted) {
          setState(() {
            _error = mensaje;
            _escuchando = false;
          });
        }
      },
    );
  }

  @override
  void dispose() {
    _voz.dispose();
    super.dispose();
  }

  Future<void> _alternar() async {
    if (_escuchando) {
      await _voz.stop();
      if (mounted) {
        setState(() => _escuchando = false);
        _procesar(_transcripcion);
      }
      return;
    }
    setState(() {
      _error = null;
      _resultado = null;
      _transcripcion = '';
    });
    await _voz.start(idioma: _idioma);
    if (mounted) {
      setState(() => _escuchando = _voz.escuchando);
    }
  }

  Future<void> _procesar(String texto) async {
    if (texto.trim().isEmpty) {
      return;
    }
    final resultado = parseVoiceOrder(texto, widget.productos);
    setState(() => _resultado = resultado);

    // Lo que no está en el catálogo local se intenta buscar en línea
    // (si hay conexión); si aparece, se mueve a la lista de detectados.
    final buscar = widget.onBuscarEnLinea;
    if (buscar == null || resultado.noEncontrados.isEmpty) {
      return;
    }
    for (final faltante in resultado.noEncontrados.toList()) {
      try {
        final producto = await buscar(faltante.texto);
        if (!mounted) {
          return;
        }
        if (producto == null) {
          continue;
        }
        setState(() {
          resultado.noEncontrados.remove(faltante);
          final existente = resultado.items.indexWhere(
            (item) => item.producto.id == producto.id,
          );
          if (existente >= 0) {
            resultado.items[existente].cantidad += faltante.cantidad;
          } else {
            resultado.items.add(
              VoiceCartItem(
                producto: producto,
                cantidad: faltante.cantidad,
              ),
            );
          }
        });
      } catch (_) {
        // Sin conexión: queda como no encontrado.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final resultado = _resultado;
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
              _BotonMicro(
                escuchando: _escuchando,
                soportado: voiceSupported,
                onTap: _alternar,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _escuchando ? 'Escuchando...' : 'Dictar productos',
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    Text(
                      _escuchando
                          ? 'Di los productos y cantidades'
                          : 'Ej. "dos doritos y una coca"',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.mint,
                      ),
                    ),
                  ],
                ),
              ),
              if (_escuchando)
                TextButton(onPressed: _alternar, child: const Text('Listo')),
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
                style: const TextStyle(fontSize: 13.5, color: AppTheme.ivory),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            GlassErrorBox(message: _error!),
          ],
          if (!voiceSupported) ...[
            const SizedBox(height: 8),
            Text(
              'Dictado no disponible en este navegador. Puedes escribir el código o usar el buscador.',
              style: TextStyle(
                fontSize: 11.5,
                color: AppTheme.mint.withValues(alpha: 0.9),
              ),
            ),
          ],
          if (resultado != null && !resultado.vacio) ...[
            const SizedBox(height: 8),
            for (final item in resultado.items)
              _FilaDictada(
                nombre: item.producto.nombre,
                detalle:
                    '${formatMoney(item.producto.precioVenta)} c/u · '
                    '${formatMoney(item.subtotal)}',
                cantidad: item.cantidad,
                onMenos: () => setState(() {
                  if (item.cantidad > 1) item.cantidad -= 1;
                }),
                onMas: () => setState(() => item.cantidad += 1),
                onQuitar: () => setState(() {
                  resultado.items.remove(item);
                }),
              ),
            for (final faltante in resultado.noEncontrados)
              _FilaNoEncontrada(
                faltante: faltante,
                onMonto: () => widget.onMontoManual(faltante.texto),
                onCrear: () async {
                  final creado = await widget.onCrearProducto(faltante.texto);
                  if (creado && mounted) {
                    setState(() {
                      resultado.noEncontrados.remove(faltante);
                    });
                  }
                },
              ),
            const SizedBox(height: 6),
            GlassButton(
              label: 'Agregar a la cuenta',
              icon: Icons.add_shopping_cart_rounded,
              primary: true,
              fontSize: 15,
              padding: const EdgeInsets.symmetric(vertical: 13),
              onPressed: resultado.items.isEmpty
                  ? null
                  : () {
                      widget.onAgregar(resultado.items);
                      setState(() {
                        _resultado = null;
                        _transcripcion = '';
                      });
                    },
            ),
          ],
        ],
      ),
    );
  }
}

class _BotonMicro extends StatelessWidget {
  const _BotonMicro({
    required this.escuchando,
    required this.soportado,
    required this.onTap,
  });

  final bool escuchando;
  final bool soportado;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: escuchando
          ? AppTheme.sand.withValues(alpha: 0.22)
          : const Color(0xCC1C3D42),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: escuchando ? AppTheme.sand : AppTheme.glassBorder,
              width: escuchando ? 2 : 1,
            ),
          ),
          child: Icon(
            escuchando ? Icons.stop_rounded : Icons.mic_rounded,
            size: 26,
            color: soportado ? AppTheme.sand : AppTheme.mint,
          ),
        ),
      ),
    );
  }
}

class _FilaDictada extends StatelessWidget {
  const _FilaDictada({
    required this.nombre,
    required this.detalle,
    required this.cantidad,
    required this.onMenos,
    required this.onMas,
    required this.onQuitar,
  });

  final String nombre;
  final String detalle;
  final int cantidad;
  final VoidCallback onMenos;
  final VoidCallback onMas;
  final VoidCallback onQuitar;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ivory,
                  ),
                ),
                Text(
                  detalle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.remove_rounded,
            size: 32,
            iconSize: 16,
            tooltip: 'Menos',
            onPressed: onMenos,
          ),
          SizedBox(
            width: 26,
            child: Text(
              '$cantidad',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppTheme.ivory,
              ),
            ),
          ),
          GlassIconButton(
            icon: Icons.add_rounded,
            size: 32,
            iconSize: 16,
            tooltip: 'Más',
            onPressed: onMas,
          ),
          GlassIconButton(
            icon: Icons.close_rounded,
            size: 32,
            iconSize: 16,
            color: AppTheme.terracottaLight,
            tooltip: 'Quitar',
            onPressed: onQuitar,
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
