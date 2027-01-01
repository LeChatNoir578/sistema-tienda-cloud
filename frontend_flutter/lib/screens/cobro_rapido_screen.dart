import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../screens/deudores_screen.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/landscape_background.dart';
import '../services/offline_queue.dart';
import '../widgets/responsive_layout.dart';
import '../theme/app_theme.dart';

/// Calculadora de Venta / Cobro Rápido.
///
/// Diseño oscuro minimalista: sin `BackdropFilter`, sin `AnimationController`
/// ni animaciones por frame. El display (operación, total, conteo y cambio)
/// se reconstruye solo cuando cambia el cálculo (ValueNotifier); el teclado,
/// los chips y los atajos quedan fuera del builder.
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

  static Route<void> route() =>
      instantRoute<void>(const CobroRapidoScreen());

  @override
  State<CobroRapidoScreen> createState() => _CobroRapidoScreenState();
}

/// Snapshot del cálculo, expuesto al display para que solo ese bloque
/// reconstruya al cambiar.
class Calculo {
  const Calculo({
    required this.expresion,
    required this.total,
    required this.articulos,
    required this.cambio,
    required this.pago,
  });

  /// Texto secundario: la operación en curso (ej. `45.00 + 75.00 + 12.00`).
  final String expresion;

  /// Total actual (en curso o resulta).
  final double total;

  /// Conteo de artículos (montos confirmados + notas sin código).
  final int articulos;

  /// Cambio del cliente (`pago - total`) cuando el pago lo cubre.
  final double? cambio;

  /// Monto de pago elegido con "Paga con:"; `null` si no hay pago.
  final double? pago;
}

class _CobroRapidoScreenState extends State<CobroRapidoScreen> {
  late final _Calculadora _calculadora = _Calculadora();
  late final TextEditingController _notaController = TextEditingController();

  @override
  void dispose() {
    _notaController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Handlers de los controles
  // ---------------------------------------------------------------------

  void _agregarNota(String texto) {
    if (texto.trim().isEmpty) return;
    _calculadora.agregarNota(texto);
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

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final config = AppSettings.countryConfig;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: LandscapeBackground(
        safeArea: true,
        child: ResponsiveCenter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Encabezado(config: config),
                const SizedBox(height: 12),
                // El display (operación, total, conteo, cambio) reconstruye
                // solo este bloque al tocar teclas o cambiar de pago.
                Expanded(
                  child: ValueListenableBuilder<Calculo>(
                    valueListenable: _calculadora.display,
                    builder: (context, calculo, _) => Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PantallaResultado(
                          calculo: calculo,
                        ),
                        const SizedBox(height: 12),
                        _DetalleCobro(
                          notaController: _notaController,
                          onAgregarNota: _agregarNota,
                          onUsarPago: (valor) => _calculadora.usarPago(valor),
                          totalParaExacto: _calculadora.snapshot().total,
                        ),
                        if (calculo.cambio != null)
                          ...[
                            const SizedBox(height: 12),
                            _LineaCambio(
                              cambio: calculo.cambio!,
                            ),
                          ]
                        else if (calculo.pago != null)
                          ...[
                            const SizedBox(height: 12),
                            _LineaFaltante(
                              total: calculo.total,
                              pago: calculo.pago!,
                            ),
                          ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _buildAtajos(),
                const SizedBox(height: 12),
                _buildTeclado(),
                const SizedBox(height: 12),
                _buildAcciones(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Controles: atajos (+10, +20, +50, +100)
  // ---------------------------------------------------------------------

  Widget _buildAtajos() {
    return Row(
      children: [
        for (final entrada in const [
          ('+10', 10.0),
          ('+20', 20.0),
          ('+50', 50.0),
          ('+100', 100.0),
        ])
          _Atajo(
            label: entrada.$1,
            onTap: () => _calculadora.atajo(entrada.$2),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------
  // Controles: teclado estático (7 8 9 + / 4 5 6 - / 1 2 3 C / 0 00 . ⌫)
  // ---------------------------------------------------------------------

  static const List<List<String>> _filasTeclado = <List<String>>[
    <String>['7', '8', '9', '+'],
    <String>['4', '5', '6', '-'],
    <String>['1', '2', '3', 'C'],
    <String>['0', '00', '.', '⌫'],
  ];

  Widget _buildTeclado() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final fila in _filasTeclado)
          Row(
            children: [
              for (final tecla in fila)
                Expanded(
                  child: _TeclaKey(
                    label: tecla,
                    onTap: () => _calculadora.key(tecla),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  // ---------------------------------------------------------------------
  // Acciones inferiores
  // ---------------------------------------------------------------------

  Widget _buildAcciones() {
    final calculo = _calculadora.snapshot();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassButton(
          label: 'COBRAR · ${formatMoney(calculo.total)}',
          primary: true,
          icon: Icons.check_rounded,
          onPressed: calculo.total > 0 ? _cobrar : null,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _AccionSecundario(
                label: 'Fiado / Libreta',
                onTap: _irAFiado,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _AccionSecundario(
                label: 'Agregar a Ticket / Guardar',
                onTap: _agregarACuenta,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------
// Encabezado: botón de regreso, título MaLife, selector de moneda/país
// y badge de sincronización.
// ---------------------------------------------------------------------

class _Encabezado extends StatelessWidget {
  const _Encabezado({required this.config});

  final CountryConfig config;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 20,
      child: Row(
        children: [
          _BotonVolver(),
          const SizedBox(width: 10),
          Text(
            'MaLife',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppTheme.ivory,
            ),
          ),
          const Spacer(),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              _SelectorPais(config: config),
              const _EstadoSync(),
            ],
          ),
        ],
      ),
    );
  }
}

class _BotonVolver extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).pop(),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xCC1C3D42),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.glassBorder),
        ),
        child: Text(
          '←',
          style: TextStyle(fontSize: 16, color: AppTheme.sandLight),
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
    final acento = config.accentColor ?? AppTheme.sand;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xCC1C3D42),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: acento.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            config.animalEmoji,
            style: const TextStyle(fontSize: 14, height: 1),
          ),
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

// ---------------------------------------------------------------------
// Pantalla de resultado: operación, total, conteo y cambio.
// ---------------------------------------------------------------------

class _PantallaResultado extends StatelessWidget {
  const _PantallaResultado({required this.calculo});

  final Calculo calculo;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Texto secundario: la operación en curso.
        Text(
          calculo.expresion.isEmpty ? '0' : calculo.expresion,
          textAlign: TextAlign.end,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13,
            color: AppTheme.silverMuted,
          ),
        ),
        const SizedBox(height: 4),
        // Total grande con la moneda local.
        FittedBox(
          fit: BoxFit.scaleDown,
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
        // Conteo de artículos.
        Text(
          '${calculo.articulos} artículos',
          style: const TextStyle(fontSize: 12, color: AppTheme.silverMuted),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------
// Detalle: campo de nota sin código y chips "Paga con:".
// ---------------------------------------------------------------------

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
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Text(
            'Paga con:',
            style: const TextStyle(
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
              _ChipPago(
                label: '${valor.toInt()}',
                onTap: () => onUsarPago(valor),
              ),
            _ChipPago(
              label: 'Exacto',
              onTap: () => onUsarPago(totalParaExacto),
            ),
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

// ---------------------------------------------------------------------
// Línea de cambio / falta de pago.
// ---------------------------------------------------------------------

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

// ---------------------------------------------------------------------
// Teclas del teclado (botones grandes y táctiles, sin animaciones).
// ---------------------------------------------------------------------

class _TeclaKey extends StatelessWidget {
  const _TeclaKey({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1C3D42),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppTheme.sandLight,
            ),
          ),
        ),
      ),
    );
  }
}

class _Atajo extends StatelessWidget {
  const _Atajo({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xCC1C3D42),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppTheme.sand,
            ),
          ),
        ),
      ),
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
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppTheme.sand,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Máquina de cálculo (operaciones con + y -) que notifica cambios.
// ---------------------------------------------------------------------

class _Calculadora extends ChangeNotifier {
  static const Calculo _inicial = Calculo(
    expresion: '',
    total: 0,
    articulos: 0,
    cambio: null,
    pago: null,
  );

  final ValueNotifier<Calculo> display =
      ValueNotifier<Calculo>(_inicial);

  String _entrada = '';
  double _acumulado = 0;
  final List<String> _tokens = <String>[];
  String? _operador;
  bool _resultadoListo = false;

  double? _pago;
  final List<String> _notas = <String>[];

  double get _entradaValor => double.tryParse(_entrada) ?? 0;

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
        _aplicarOperador(valor);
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
        break;
    }
    _notificar();
  }

  /// Toca una tecla del teclado: ejecuta la acción y vibra.
  void key(String valor) {
    if (valor == '00') valor = '0';
    _tecla(valor);
    _vibrar();
  }

  /// Atajo del tipo +10 / +20 / +50 / +100: agrega el valor como un
  /// nuevo monto de la expresión.
  void atajo(double valor) {
    _vibrar();
    final nuevo = _numeroTexto(_redondear(valor));
    if (!_resultadoListo && _entrada.isNotEmpty) {
      _tokens.add(_entrada);
      _acumulado = _redondear(_acumulado + _redondear(_entradaValor));
      _entrada = '';
    }
    if (_tokens.where((t) => t != '+' && t != '-').isNotEmpty) {
      _tokens.add('+');
    }
    _tokens.add(nuevo);
    _acumulado = _redondear(_acumulado + _redondear(valor));
    _notificar();
  }

  /// Elige un monto de pago ("Paga con:" / "Exacto").
  void usarPago(double valor) {
    _pago = valor;
    _notificar();
  }

  /// Agrega una nota de producto sin código / a granel.
  void agregarNota(String nota) {
    final texto = nota.trim();
    if (texto.isEmpty) return;
    _notas.add(texto);
    _notificar();
  }

  List<String> get notas => List<String>.unmodifiable(_notas);

  /// Publica el snapshot en el [display] y notifica a los listeners.
  void _notificar() {
    display.value = snapshot();
    notifyListeners();
  }

  /// Snapshot del estado actual: lo consume el display.
  Calculo snapshot() {
    final total = _resultadoVisible;
    double? cambio;
    final pago = _pago;
    if (pago != null && pago >= total) {
      cambio = _redondear(pago - total);
    }
    final numeros = _tokens.where((t) => t != '+' && t != '-').length;
    return Calculo(
      expresion: _expresion,
      total: total,
      articulos: numeros + _notas.length,
      cambio: cambio,
      pago: pago,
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
              texto = 'Todo sincronizado · Offline Listo';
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
