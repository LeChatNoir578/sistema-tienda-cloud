import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../screens/deudores_screen.dart';
import '../services/offline_queue.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/landscape_background.dart';
import '../widgets/responsive_layout.dart';
import '../theme/app_theme.dart';

/// Calculadora de Venta / Cobro Rápido.
///
/// Diseño oscuro minimalista: sin `BackdropFilter`, sin `AnimationController`
/// ni animaciones por frame. El display/resultado se reconstruye solo cuando
/// cambia el cálculo (ValueNotifier); el teclado queda estático.
class CobroRapidoScreen extends StatefulWidget {
  const CobroRapidoScreen({
    super.key,
    this.onCobrar,
    this.onIrAFiado,
    this.onAgregarACuenta,
  });

  /// Se llama al presionar COBRAR con un total listo.
  final void Function(double total, List<String> notas)? onCobrar;

  /// Se llama al presionar "Fiado / Libreta".
  final void Function()? onIrAFiado;

  /// Se llama al presionar "Agregar a Ticket / Guardar".
  final void Function(double total, List<String> notas)? onAgregarACuenta;

  static Route<void> route() => instantRoute<void>(const CobroRapidoScreen());

  @override
  State<CobroRapidoScreen> createState() => _CobroRapidoScreenState();
}

/// Snapshot del cálculo para que solo el display se reconstruya.
class Calculo {
  const Calculo({
    required this.expresion,
    required this.total,
    required this.articulos,
    required this.cambio,
    required this.pago,
    required this.resultadoFijado,
    required this.lineas,
  });

  final String expresion;
  final double total;
  final int articulos;
  final double? cambio;
  final double? pago;

  /// Total fijado al presionar `=` (se muestra en el resumen lateral).
  final double? resultadoFijado;

  /// Líneas de cantidades sumadas para el resumen (ej. "Venta rápida: Bs. 45").
  final List<String> lineas;
}

class _CobroRapidoScreenState extends State<CobroRapidoScreen> {
  late final _Calculadora _calculadora = _Calculadora();
  late final TextEditingController _notaController = TextEditingController();
  final ValueNotifier<bool> _vibracionActiva = ValueNotifier<bool>(true);

  @override
  void dispose() {
    _notaController.dispose();
    _vibracionActiva.dispose();
    super.dispose();
  }

  void _agregarNota(String texto) {
    if (texto.trim().isEmpty) return;
    _calculadora.agregarNota(texto);
    _notaController.clear();
  }

  void _irAFiado() {
    final callback = widget.onIrAFiado;
    if (callback != null) {
      callback();
      return;
    }
    Navigator.of(context).push(DeudoresScreen.route());
  }

  void _cobrar() {
    final calculo = _calculadora.snapshot();
    if (calculo.total <= 0) return;
    widget.onCobrar?.call(calculo.total, _calculadora.notas);
  }

  void _agregarACuenta() {
    final calculo = _calculadora.snapshot();
    widget.onAgregarACuenta?.call(calculo.total, _calculadora.notas);
  }

  void _tecla(String valor) {
    _calculadora.key(valor, vibrar: _vibracionActiva.value);
  }

  void _atajo(double valor) {
    _calculadora.atajo(valor, vibrar: _vibracionActiva.value);
  }

  @override
  Widget build(BuildContext context) {
    final config = AppSettings.countryConfig;
    final size = MediaQuery.sizeOf(context);
    final horizontal =
        MediaQuery.orientationOf(context) == Orientation.landscape ||
        size.width > size.height;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LandscapeBackground(
        safeArea: true,
        child: ResponsiveCenter(
          maxWidth: 1200,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: horizontal
                ? _buildHorizontal(config)
                : _buildVertical(config),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Modo horizontal: dos columnas (resumen izq / teclado der).
  // ---------------------------------------------------------------------

  Widget _buildHorizontal(CountryConfig config) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BarraSuperior(
          config: config,
          calculadora: _calculadora,
          onCerrar: () => Navigator.of(context).pop(),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 4,
                child: _ResumenCobro(
                  calculadora: _calculadora,
                  config: config,
                  onAgregarACuenta: _agregarACuenta,
                  onCobrar: _cobrar,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 6,
                child: _PanelTecladoHorizontal(
                  calculadora: _calculadora,
                  vibracionActiva: _vibracionActiva,
                  onTecla: _tecla,
                  onAtajo: _atajo,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------
  // Modo vertical: diseño compacto original.
  // ---------------------------------------------------------------------

  Widget _buildVertical(CountryConfig config) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _BarraSuperior(
          config: config,
          calculadora: _calculadora,
          onCerrar: () => Navigator.of(context).pop(),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ValueListenableBuilder<Calculo>(
            valueListenable: _calculadora.display,
            builder: (context, calculo, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PantallaResultado(calculo: calculo),
                const SizedBox(height: 12),
                _DetalleCobro(
                  notaController: _notaController,
                  onAgregarNota: _agregarNota,
                  onUsarPago: _calculadora.usarPago,
                  totalParaExacto: calculo.total,
                ),
                const SizedBox(height: 10),
                if (calculo.cambio != null)
                  _LineaCambio(cambio: calculo.cambio!)
                else if (calculo.pago != null)
                  _LineaFaltante(total: calculo.total, pago: calculo.pago!),
                const Spacer(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        _FilaAtajos(onAtajo: _atajo),
        const SizedBox(height: 10),
        _TecladoBasico(onTecla: _tecla),
        const SizedBox(height: 10),
        _AccionesInferiores(
          calculadora: _calculadora,
          onCobrar: _cobrar,
          onIrAFiado: _irAFiado,
          onAgregarACuenta: _agregarACuenta,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------
// Barra superior compacta (horizontal y vertical).
// ---------------------------------------------------------------------

class _BarraSuperior extends StatelessWidget {
  const _BarraSuperior({
    required this.config,
    required this.calculadora,
    required this.onCerrar,
  });

  final CountryConfig config;
  final _Calculadora calculadora;
  final VoidCallback onCerrar;

  @override
  Widget build(BuildContext context) {
    final ancho = MediaQuery.sizeOf(context).width;
    final mostrarSync = ancho >= 700;
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 18,
      child: Row(
        children: [
          _BotonCerrar(onTap: onCerrar),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'MaLife • Cuenta de cobro',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppTheme.ivory,
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (mostrarSync) ...[
            const _EstadoSync(),
            const SizedBox(width: 8),
          ],
          _SelectorPais(config: config),
          const SizedBox(width: 8),
          _ChipCuenta(calculadora: calculadora),
        ],
      ),
    );
  }
}

class _BotonCerrar extends StatelessWidget {
  const _BotonCerrar({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.glassBorder),
        ),
        child: Text(
          'X',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppTheme.sandLight,
          ),
        ),
      ),
    );
  }
}

class _SelectorPais extends StatelessWidget {
  const _SelectorPais({required this.config});
  final CountryConfig config;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xCC1C3D42),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(config.animalEmoji,
              style: const TextStyle(fontSize: 14, height: 1)),
          const SizedBox(width: 5),
          Text(
            config.currencySymbol,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppTheme.ivory,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChipCuenta extends StatelessWidget {
  const _ChipCuenta({required this.calculadora});
  final _Calculadora calculadora;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Calculo>(
      valueListenable: calculadora.display,
      builder: (context, calculo, _) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: AppTheme.sand.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.sand.withValues(alpha: 0.45)),
          ),
          child: Text(
            'Cuenta: ${calculo.articulos} art.',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.sand,
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// Columna izquierda (horizontal): Resumen de Cobro / Resultado.
// ---------------------------------------------------------------------

class _ResumenCobro extends StatelessWidget {
  const _ResumenCobro({
    required this.calculadora,
    required this.config,
    required this.onAgregarACuenta,
    required this.onCobrar,
  });

  final _Calculadora calculadora;
  final CountryConfig config;
  final VoidCallback onAgregarACuenta;
  final VoidCallback onCobrar;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Resumen de Cobro / Resultado',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppTheme.ivory,
            ),
          ),
          const SizedBox(height: 10),
          // Solo este bloque se actualiza al cambiar el cálculo.
          Expanded(
            child: ValueListenableBuilder<Calculo>(
              valueListenable: calculadora.display,
              builder: (context, calculo, _) {
                final totalMostrar =
                    calculo.resultadoFijado ?? calculo.total;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.sand.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppTheme.sand.withValues(alpha: 0.45),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Total calculado',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.silverMuted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '= ${formatMoney(totalMostrar)}',
                              style: TextStyle(
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.sand,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      calculo.expresion.isEmpty
                          ? 'Operación: 0'
                          : 'Operación: ${calculo.expresion}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.silverMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: calculo.lineas.isEmpty
                          ? const Center(
                              child: Text(
                                'Sin cantidades sumadas',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.silverMuted,
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: calculo.lineas.length,
                              itemBuilder: (context, index) {
                                final linea = calculo.lineas[index];
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    linea,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppTheme.ivory,
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                    if (calculo.cambio != null) ...[
                      const SizedBox(height: 8),
                      _LineaCambio(cambio: calculo.cambio!),
                    ],
                    const SizedBox(height: 10),
                    GlassButton(
                      label: 'Agregar a la cuenta',
                      icon: Icons.add_shopping_cart_rounded,
                      onPressed:
                          calculo.total > 0 ? onAgregarACuenta : null,
                    ),
                    const SizedBox(height: 8),
                    GlassButton(
                      label: 'COBRAR • ${formatMoney(totalMostrar)}',
                      primary: true,
                      icon: Icons.check_rounded,
                      onPressed: totalMostrar > 0 ? onCobrar : null,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Columna derecha (horizontal): teclado y operación.
// ---------------------------------------------------------------------

class _PanelTecladoHorizontal extends StatelessWidget {
  const _PanelTecladoHorizontal({
    required this.calculadora,
    required this.vibracionActiva,
    required this.onTecla,
    required this.onAtajo,
  });

  final _Calculadora calculadora;
  final ValueNotifier<bool> vibracionActiva;
  final ValueChanged<String> onTecla;
  final ValueChanged<double> onAtajo;

  static const _filas = <List<String>>[
    ['7', '8', '9', '÷', 'C'],
    ['4', '5', '6', '×', '⌫'],
    ['1', '2', '3', '-', '+'],
    ['0', '00', '.', '='],
  ];

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(14),
      borderRadius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _FilaAtajos(onAtajo: onAtajo, compacta: true)),
              const SizedBox(width: 10),
              ValueListenableBuilder<bool>(
                valueListenable: vibracionActiva,
                builder: (context, activa, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Vibración táctil',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.silverMuted,
                        ),
                      ),
                      SizedBox(
                        height: 28,
                        child: Switch(
                          value: activa,
                          onChanged: (v) => vibracionActiva.value = v,
                          activeThumbColor: AppTheme.sand,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          ValueListenableBuilder<Calculo>(
            valueListenable: calculadora.display,
            builder: (context, calculo, _) {
              return Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xCC10262A),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.glassBorder),
                ),
                child: Text(
                  calculo.expresion.isEmpty ? '0' : calculo.expresion,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.ivory,
                    height: 1.2,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Column(
              children: [
                for (final fila in _filas)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          for (final tecla in fila)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: _TeclaKey(
                                  label: tecla,
                                  destacado: tecla == '=',
                                  onTap: () => onTecla(tecla),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Widgets compartidos (vertical/horizontal).
// ---------------------------------------------------------------------

class _PantallaResultado extends StatelessWidget {
  const _PantallaResultado({required this.calculo});
  final Calculo calculo;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          calculo.expresion.isEmpty ? '0' : calculo.expresion,
          textAlign: TextAlign.end,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: AppTheme.silverMuted),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            formatMoney(calculo.total),
            style: TextStyle(
              fontSize: 44,
              height: 1.05,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
              color: AppTheme.sand,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '${calculo.articulos} artículos',
          style: const TextStyle(fontSize: 12, color: AppTheme.silverMuted),
        ),
      ],
    );
  }
}

class _DetalleCobro extends StatelessWidget {
  const _DetalleCobro({
    required this.notaController,
    required this.onAgregarNota,
    required this.onUsarPago,
    required this.totalParaExacto,
  });

  final TextEditingController notaController;
  final ValueChanged<String> onAgregarNota;
  final ValueChanged<double> onUsarPago;
  final double totalParaExacto;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassTextField(
          controller: notaController,
          hint: '+ Agregar producto sin código / nota rápida',
          icon: Icons.edit_note_outlined,
          textInputAction: TextInputAction.done,
          onSubmitted: onAgregarNota,
        ),
        const SizedBox(height: 10),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            'Paga con:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppTheme.silverMuted,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final valor in const [100.0, 200.0, 500.0])
              _ChipPago(label: '${valor.toInt()}', onTap: () => onUsarPago(valor)),
            _ChipPago(label: 'Exacto', onTap: () => onUsarPago(totalParaExacto)),
          ],
        ),
      ],
    );
  }
}

class _ChipPago extends StatelessWidget {
  const _ChipPago({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.glassBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppTheme.sand,
          ),
        ),
      ),
    );
  }
}

class _LineaCambio extends StatelessWidget {
  const _LineaCambio({required this.cambio});
  final double cambio;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.amber.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Su cambio:',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppTheme.amber,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(cambio),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppTheme.amber,
            ),
          ),
        ],
      ),
    );
  }
}

class _LineaFaltante extends StatelessWidget {
  const _LineaFaltante({required this.total, required this.pago});
  final double total;
  final double pago;

  @override
  Widget build(BuildContext context) {
    final falta = total - pago;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.danger.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Faltan:',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppTheme.danger,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(falta),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppTheme.danger,
            ),
          ),
        ],
      ),
    );
  }
}

class _FilaAtajos extends StatelessWidget {
  const _FilaAtajos({required this.onAtajo, this.compacta = false});
  final ValueChanged<double> onAtajo;
  final bool compacta;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final entrada in const [
          ('+10', 10.0),
          ('+20', 20.0),
          ('+50', 50.0),
          ('+100', 100.0),
        ])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _Atajo(
                label: entrada.$1,
                compacta: compacta,
                onTap: () => onAtajo(entrada.$2),
              ),
            ),
          ),
      ],
    );
  }
}

class _Atajo extends StatelessWidget {
  const _Atajo({required this.label, required this.onTap, this.compacta = false});
  final String label;
  final VoidCallback onTap;
  final bool compacta;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: compacta ? 36 : 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.glassBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: compacta ? 12 : 14,
            fontWeight: FontWeight.w800,
            color: AppTheme.sand,
          ),
        ),
      ),
    );
  }
}

class _TecladoBasico extends StatelessWidget {
  const _TecladoBasico({required this.onTecla});
  final ValueChanged<String> onTecla;

  static const _filas = <List<String>>[
    ['7', '8', '9', '+'],
    ['4', '5', '6', '-'],
    ['1', '2', '3', 'C'],
    ['0', '00', '.', '⌫'],
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final fila in _filas)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                for (final tecla in fila)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: _TeclaKey(
                        label: tecla,
                        onTap: () => onTecla(tecla),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TeclaKey extends StatelessWidget {
  const _TeclaKey({required this.label, required this.onTap, this.destacado = false});
  final String label;
  final VoidCallback onTap;
  final bool destacado;

  @override
  Widget build(BuildContext context) {
    final fondo = destacado ? AppTheme.sand : const Color(0xFF1C3D42);
    final colorTexto = destacado ? AppTheme.velvetBlack : AppTheme.sandLight;
    final borde = destacado ? AppTheme.sand : AppTheme.glassBorder;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fondo,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borde),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: colorTexto,
            ),
          ),
        ),
      ),
    );
  }
}

class _AccionesInferiores extends StatelessWidget {
  const _AccionesInferiores({
    required this.calculadora,
    required this.onCobrar,
    required this.onIrAFiado,
    required this.onAgregarACuenta,
  });

  final _Calculadora calculadora;
  final VoidCallback onCobrar;
  final VoidCallback onIrAFiado;
  final VoidCallback onAgregarACuenta;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Calculo>(
      valueListenable: calculadora.display,
      builder: (context, calculo, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GlassButton(
              label: 'COBRAR • ${formatMoney(calculo.total)}',
              primary: true,
              icon: Icons.check_rounded,
              onPressed: calculo.total > 0 ? onCobrar : null,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _AccionSecundario(
                    label: 'Fiado / Libreta',
                    onTap: onIrAFiado,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _AccionSecundario(
                    label: 'Agregar a Ticket / Guardar',
                    onTap: onAgregarACuenta,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _AccionSecundario extends StatelessWidget {
  const _AccionSecundario({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.glassBorder),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppTheme.sand,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Máquina de cálculo (+ - × ÷ =) con resultado fijado y vibración opcional.
// ---------------------------------------------------------------------

class _Calculadora extends ChangeNotifier {
  static const Calculo _inicial = Calculo(
    expresion: '',
    total: 0,
    articulos: 0,
    cambio: null,
    pago: null,
    resultadoFijado: null,
    lineas: <String>[],
  );

  final ValueNotifier<Calculo> display = ValueNotifier<Calculo>(_inicial);

  String _entrada = '';
  double _acumulado = 0;
  final List<String> _tokens = <String>[];
  String? _operador;
  bool _resultadoListo = false;
  double? _resultadoFijado;
  double? _pago;
  final List<String> _notas = <String>[];

  double get _entradaValor => double.tryParse(_entrada) ?? 0;
  List<String> get notas => List<String>.unmodifiable(_notas);

  double _redondear(double valor) {
    if (!valor.isFinite) return 0;
    return double.parse(valor.toStringAsFixed(2));
  }

  double? _calcular(double izquierda, String operador, double derecha) {
    switch (operador) {
      case '+':
        return _redondear(izquierda + derecha);
      case '-':
        return _redondear(izquierda - derecha);
      case '×':
        return _redondear(izquierda * derecha);
      case '÷':
        if (derecha == 0) return null;
        return _redondear(izquierda / derecha);
    }
    return null;
  }

  String _numeroTexto(double valor) {
    final redondeado = _redondear(valor);
    if (redondeado == redondeado.roundToDouble()) {
      return redondeado.toInt().toString();
    }
    return redondeado
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  double get _resultadoVisible {
    if (_resultadoListo) return _acumulado;
    final operador = _operador;
    if (operador == null) {
      return _entrada.isEmpty ? _acumulado : _redondear(_entradaValor);
    }
    if (_entrada.isEmpty) return _acumulado;
    return _calcular(_acumulado, operador, _entradaValor) ?? _acumulado;
  }

  String get _expresion {
    final partes = <String>[..._tokens];
    if (!_resultadoListo && _entrada.isNotEmpty) {
      partes.add(_entrada);
    }
    return partes.join(' ');
  }

  void _reiniciar() {
    _entrada = '';
    _acumulado = 0;
    _tokens.clear();
    _operador = null;
    _resultadoListo = false;
    _resultadoFijado = null;
  }

  void _aplicarOperador(String nuevoOperador) {
    if (_resultadoListo) {
      _tokens
        ..clear()
        ..add(_numeroTexto(_acumulado))
        ..add(nuevoOperador);
      _operador = nuevoOperador;
      _resultadoListo = false;
      _entrada = '';
      _resultadoFijado = null;
      return;
    }

    final operadorActual = _operador;
    if (operadorActual == null) {
      if (_entrada.isEmpty) return;
      _tokens
        ..clear()
        ..add(_entrada)
        ..add(nuevoOperador);
      _acumulado = _redondear(_entradaValor);
      _operador = nuevoOperador;
      _entrada = '';
      return;
    }

    if (_entrada.isEmpty) {
      if (_tokens.isNotEmpty) {
        _tokens[_tokens.length - 1] = nuevoOperador;
      } else {
        _tokens.add(nuevoOperador);
      }
      _operador = nuevoOperador;
      return;
    }

    final calculado = _calcular(_acumulado, operadorActual, _entradaValor);
    if (calculado == null) return;
    _tokens
      ..add(_entrada)
      ..add(nuevoOperador);
    _acumulado = calculado;
    _operador = nuevoOperador;
    _entrada = '';
  }

  void _evaluar() {
    final operador = _operador;
    if (operador != null && _entrada.isEmpty) {
      final primer = _tokens.isNotEmpty ? _tokens.first : '';
      _tokens
        ..clear()
        ..add(primer);
      _acumulado = _redondear(_acumulado);
      _operador = null;
      _entrada = '';
      _resultadoListo = true;
      _resultadoFijado = _acumulado;
      return;
    }
    if (_resultadoListo) {
      _resultadoFijado = _acumulado;
      return;
    }
    if (_entrada.isEmpty) {
      _resultadoFijado = _resultadoVisible;
      return;
    }
    if (operador == null) {
      _tokens.add(_entrada);
      _acumulado = _redondear(_entradaValor);
      _entrada = '';
      _resultadoListo = true;
      _resultadoFijado = _acumulado;
      return;
    }
    final calculado = _calcular(_acumulado, operador, _entradaValor);
    if (calculado == null) return;
    _tokens.add(_entrada);
    _acumulado = calculado;
    _operador = null;
    _entrada = '';
    _resultadoListo = true;
    _resultadoFijado = _acumulado;
  }

  void _tecla(String valor) {
    switch (valor) {
      case '⌫':
        if (!_resultadoListo && _operador != null && _entrada.isEmpty) {
          final primer = _tokens.isNotEmpty ? _tokens.first : '';
          _operador = null;
          _tokens.clear();
          _entrada = primer;
        } else if (!_resultadoListo && _entrada.isNotEmpty) {
          _entrada = _entrada.substring(0, _entrada.length - 1);
        }
        _resultadoFijado = null;
        break;
      case '.':
        if (_resultadoListo) _reiniciar();
        if (_entrada.isEmpty) {
          _entrada = '0.';
        } else if (!_entrada.contains('.')) {
          _entrada = '$_entrada.';
        }
        break;
      case 'C':
        _reiniciar();
        break;
      case '+':
      case '-':
      case '×':
      case '÷':
        _aplicarOperador(valor);
        break;
      case '=':
        _evaluar();
        break;
      default:
        if (_resultadoListo) _reiniciar();
        if (_entrada.length >= 10) break;
        final punto = _entrada.indexOf('.');
        if (punto != -1 && _entrada.length - punto > 2) break;
        if (_entrada == '0') {
          _entrada = valor;
        } else {
          _entrada = '$_entrada$valor';
        }
        _resultadoFijado = null;
        break;
    }
    _notificar();
  }

  /// Toca una tecla del teclado: ejecuta la acción y vibra si está activo.
  void key(String valor, {required bool vibrar}) {
    if (valor == '00') {
      _tecla('0');
      _tecla('0');
      if (vibrar) _vibrar();
      return;
    }
    _tecla(valor);
    if (vibrar) _vibrar();
  }

  /// Atajo +10/+20/+50/+100.
  void atajo(double valor, {required bool vibrar}) {
    if (vibrar) _vibrar();
    final nuevo = _numeroTexto(_redondear(valor));
    if (!_resultadoListo && _entrada.isNotEmpty) {
      _tokens.add(_entrada);
      _acumulado = _redondear(_acumulado + _redondear(_entradaValor));
      _entrada = '';
    }
    if (_tokens.where((t) => !_esOperador(t)).isNotEmpty) {
      _tokens.add('+');
      _operador = '+';
    }
    _tokens.add(nuevo);
    _acumulado = _redondear(_acumulado + _redondear(valor));
    _resultadoListo = false;
    _resultadoFijado = null;
    _notificar();
  }

  bool _esOperador(String t) =>
      t == '+' || t == '-' || t == '×' || t == '÷';

  void usarPago(double valor) {
    _pago = valor;
    _notificar();
  }

  void agregarNota(String nota) {
    final texto = nota.trim();
    if (texto.isEmpty) return;
    _notas.add(texto);
    _notificar();
  }

  void _notificar() {
    display.value = snapshot();
    notifyListeners();
  }

  Calculo snapshot() {
    final total = _resultadoVisible;
    double? cambio;
    final pago = _pago;
    if (pago != null && pago >= total) {
      cambio = _redondear(pago - total);
    }
    final numeros = _tokens.where((t) => !_esOperador(t)).toList();
    // Si hay una entrada en curso sin confirmar, también cuenta como artículo.
    final enCurso = (!_resultadoListo && _entrada.isNotEmpty) ? 1 : 0;
    final lineas = <String>[
      for (final n in numeros) 'Venta rápida: ${formatMoney(double.tryParse(n) ?? 0)}',
      for (final nota in _notas) 'Nota: $nota',
    ];
    return Calculo(
      expresion: _expresion,
      total: total,
      articulos: numeros.length + enCurso + _notas.length,
      cambio: cambio,
      pago: pago,
      resultadoFijado: _resultadoFijado,
      lineas: lineas,
    );
  }

  void _vibrar() {
    unawaited(HapticFeedback.lightImpact());
  }
}

/// Badge discreto de estado de sincronización (aislado en su propio widget).
class _EstadoSync extends StatelessWidget {
  const _EstadoSync();

  @override
  Widget build(BuildContext context) {
    final queue = OfflineQueue.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: queue.sincronizando,
      builder: (context, subiendo, _) {
        return ValueListenableBuilder<int>(
          valueListenable: queue.pendientes,
          builder: (context, pendientes, _) {
            final String texto;
            final Color color;
            if (subiendo) {
              texto = 'Subiendo datos...';
              color = AppTheme.sand;
            } else if (pendientes > 0) {
              texto = 'Sin conexión · $pendientes guardadas';
              color = AppTheme.warning;
            } else {
              texto = 'Todo sincronizado • Offline';
              color = AppTheme.success;
            }
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xCC1F3B40),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: color.withValues(alpha: 0.45)),
              ),
              child: Text(
                texto,
                style: TextStyle(fontSize: 10.5, color: color),
              ),
            );
          },
        );
      },
    );
  }
}
