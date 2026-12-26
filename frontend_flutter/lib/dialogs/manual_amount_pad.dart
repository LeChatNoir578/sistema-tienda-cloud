import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/assistant_bridge.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';

/// Teclado numérico grande tipo caja registradora para cobrar un monto
/// directo sin escanear ni buscar.
///
/// Permite calcular el total con `+`, `-`, `×` y `÷` (por ejemplo `15 + 22 + 8`,
/// `35 - 10`, `35 × 3` o `35 ÷ 2`), limpiar con `C` y agregarlo a la cuenta
/// como un renglón libre (sin descontar inventario).
class ManualAmountPad extends StatefulWidget {
  const ManualAmountPad({super.key, required this.onAdd, this.initialConcept});

  /// Concepto precargado (ej. texto dictado no encontrado).
  final String? initialConcept;

  /// Recibe el monto total y el concepto (nunca vacío).
  final void Function(double monto, String concepto) onAdd;

  @override
  State<ManualAmountPad> createState() => _ManualAmountPadState();
}

class _ManualAmountPadState extends State<ManualAmountPad> {
  late final TextEditingController _concepto = TextEditingController(
    text: widget.initialConcept ?? 'Venta rápida',
  );

  String _entrada = '';
  double _acumulado = 0;
  final List<String> _tokens = <String>[];
  String? _operador;
  bool _resultadoListo = false;
  String? _aviso;

  @override
  void initState() {
    super.initState();
    // La calculadora necesita todo el teclado libre: oculta la burbuja IA
    // mientras está visible y la restaura al salir.
    AssistantBridge.instance.ocultarBurbuja(this, true);
  }

  @override
  void dispose() {
    AssistantBridge.instance.ocultarBurbuja(this, false);
    _concepto.dispose();
    super.dispose();
  }

  double get _entradaValor => double.tryParse(_entrada) ?? 0;

  double _redondear(double valor) {
    if (!valor.isFinite) return 0;
    return double.parse(valor.toStringAsFixed(2));
  }

  /// Aplica una operación; devuelve `null` si divide entre cero.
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

  bool get _divisionPorCeroPendiente =>
      !_resultadoListo &&
      _operador == '÷' &&
      _entrada.isNotEmpty &&
      _entradaValor == 0;

  /// Aviso guardado o división entre cero detectada en vivo antes de calcular.
  String? get _avisoVisible {
    final aviso = _aviso;
    if (aviso != null) return aviso;
    if (_divisionPorCeroPendiente) return 'No se puede dividir entre 0';
    return null;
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

  bool get _puedeOperar =>
      _resultadoListo || _entrada.isNotEmpty || _operador != null;

  bool get _puedeIgual =>
      !_resultadoListo &&
      (_entrada.isNotEmpty || (_operador != null && _entrada.isEmpty));

  bool get _puedeAgregar =>
      _resultadoListo || _entrada.isNotEmpty || _operador != null;

  void _reiniciar() {
    _entrada = '';
    _acumulado = 0;
    _tokens.clear();
    _operador = null;
    _resultadoListo = false;
    _aviso = null;
  }

  void _aplicarOperador(String nuevoOperador) {
    _aviso = null;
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
      // Cambiar de operador antes de teclear el siguiente número.
      if (_tokens.isNotEmpty) {
        _tokens[_tokens.length - 1] = nuevoOperador;
      } else {
        _tokens.add(nuevoOperador);
      }
      _operador = nuevoOperador;
      return;
    }

    final calculado = _calcular(_acumulado, operadorActual, _entradaValor);
    if (calculado == null) {
      _aviso = 'No se puede dividir entre 0';
      return;
    }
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
      // Operador pendiente sin segundo número: se limpia el operador y se
      // deja el primer número como resultado.
      final primer = _tokens.isNotEmpty ? _tokens.first : '';
      _tokens
        ..clear()
        ..add(primer);
      _acumulado = _redondear(_acumulado);
      _operador = null;
      _entrada = '';
      _resultadoListo = true;
      _aviso = null;
      return;
    }
    if (_resultadoListo || _entrada.isEmpty) return;

    if (operador == null) {
      _tokens.add(_entrada);
      _acumulado = _redondear(_entradaValor);
      _entrada = '';
      _resultadoListo = true;
      _aviso = null;
      return;
    }

    final calculado = _calcular(_acumulado, operador, _entradaValor);
    if (calculado == null) {
      _aviso = 'No se puede dividir entre 0';
      return;
    }
    _tokens.add(_entrada);
    _acumulado = calculado;
    _operador = null;
    _entrada = '';
    _resultadoListo = true;
    _aviso = null;
  }

  void _tecla(String valor) {
    setState(() {
      switch (valor) {
        case '⌫':
          _aviso = null;
          if (!_resultadoListo && _operador != null && _entrada.isEmpty) {
            // Quita el operador pendiente y deja el primer número activo.
            final primer = _tokens.isNotEmpty ? _tokens.first : '';
            _operador = null;
            _tokens.clear();
            _entrada = primer;
          } else if (!_resultadoListo && _entrada.isNotEmpty) {
            _entrada = _entrada.substring(0, _entrada.length - 1);
          }
        case '.':
          _aviso = null;
          if (_resultadoListo) _reiniciar();
          if (_entrada.isEmpty) {
            _entrada = '0.';
          } else if (!_entrada.contains('.')) {
            _entrada = '$_entrada.';
          }
        case 'C':
          _reiniciar();
        case '+':
        case '-':
        case '×':
        case '÷':
          _aplicarOperador(valor);
        case '=':
          _evaluar();
        default:
          // dígitos
          _aviso = null;
          if (_resultadoListo) _reiniciar();
          if (_entrada.length >= 10) {
            return;
          }
          final punto = _entrada.indexOf('.');
          if (punto != -1 && _entrada.length - punto > 2) {
            return; // máximo 2 decimales
          }
          if (_entrada == '0') {
            _entrada = valor;
          } else {
            _entrada = '$_entrada$valor';
          }
      }
    });
    unawaited(HapticFeedback.selectionClick());
  }

  void _agregarResultado(double resultado) {
    final monto = double.parse(_redondear(resultado).toStringAsFixed(2));
    if (!monto.isFinite || monto <= 0) {
      setState(() => _aviso = 'El total debe ser mayor que 0');
      return;
    }
    final concepto = _concepto.text.trim().isEmpty
        ? 'Venta rápida'
        : _concepto.text.trim();
    widget.onAdd(monto, concepto);
    setState(_reiniciar);
  }

  void _agregar() {
    if (_resultadoListo) {
      _agregarResultado(_acumulado);
      return;
    }
    final operador = _operador;
    if (operador != null) {
      if (_entrada.isEmpty) {
        // Operador pendiente sin segundo número: se descarta y se agrega
        // el primer número como está.
        _agregarResultado(_acumulado);
        return;
      }
      final calculado = _calcular(_acumulado, operador, _entradaValor);
      if (calculado == null) {
        setState(() => _aviso = 'No se puede dividir entre 0');
        return;
      }
      _agregarResultado(calculado);
      return;
    }
    if (_entrada.isEmpty) {
      setState(() => _aviso = 'Ingresa un monto');
      return;
    }
    _agregarResultado(_redondear(_entradaValor));
  }

  @override
  Widget build(BuildContext context) {
    final operadorActivo = _resultadoListo ? null : _operador;
    final avisoVisible = _avisoVisible;
    final resultadoVisible = _resultadoVisible;
    return GlassContainer(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      borderRadius: 18,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Visor grande del monto.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppTheme.velvetSurface.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.glassBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  avisoVisible ?? (_expresion.isEmpty ? '0' : _expresion),
                  key: const ValueKey('manual-pad-expresion'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: avisoVisible == null
                        ? FontWeight.w500
                        : FontWeight.w700,
                    color: avisoVisible == null
                        ? AppTheme.roseMuted.withValues(alpha: 0.8)
                        : AppTheme.danger,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    formatMoney(resultadoVisible),
                    key: const ValueKey('manual-pad-total'),
                    style: TextStyle(
                      fontSize: 42,
                      height: 1.05,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.2,
                      color: resultadoVisible < 0
                          ? AppTheme.danger
                          : AppTheme.sand,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Concepto / nota.
          GlassTextField(
            controller: _concepto,
            hint: 'Concepto / Nota',
            icon: Icons.edit_note_rounded,
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: 10),
          // Teclado numérico propio (no depende del teclado nativo).
          for (final fila in const [
            ['7', '8', '9'],
            ['4', '5', '6'],
            ['1', '2', '3'],
            ['.', '0', '⌫'],
          ]) ...[
            Row(
              children: [
                for (final tecla in fila) ...[
                  Expanded(
                    child: _Tecla(
                      key: ValueKey('manual-key-$tecla'),
                      label: tecla,
                      onTap: () => _tecla(tecla),
                    ),
                  ),
                  if (tecla != fila.last) const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 8),
          ],
          // Barra de operaciones crystal-glass (6 botones táctiles).
          Row(
            children: [
              Expanded(
                child: _TeclaOperacion(
                  key: const ValueKey('manual-op-C'),
                  label: 'C',
                  nombre: 'Limpiar',
                  semantica: 'Limpiar operación',
                  peligro: true,
                  onTap: () => _tecla('C'),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _TeclaOperacion(
                  key: const ValueKey('manual-op-+'),
                  label: '+',
                  nombre: 'Sumar',
                  activa: operadorActivo == '+',
                  onTap: _puedeOperar ? () => _tecla('+') : null,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _TeclaOperacion(
                  key: const ValueKey('manual-op--'),
                  label: '-',
                  nombre: 'Restar',
                  activa: operadorActivo == '-',
                  onTap: _puedeOperar ? () => _tecla('-') : null,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _TeclaOperacion(
                  key: const ValueKey('manual-op-×'),
                  label: '×',
                  nombre: 'Multiplicar',
                  activa: operadorActivo == '×',
                  onTap: _puedeOperar ? () => _tecla('×') : null,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _TeclaOperacion(
                  key: const ValueKey('manual-op-÷'),
                  label: '÷',
                  nombre: 'Dividir',
                  activa: operadorActivo == '÷',
                  onTap: _puedeOperar ? () => _tecla('÷') : null,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _TeclaOperacion(
                  key: const ValueKey('manual-op-='),
                  label: '=',
                  nombre: 'Calcular',
                  semantica: 'Calcular resultado',
                  destacada: true,
                  onTap: _puedeIgual ? () => _tecla('=') : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          GlassButton(
            label: 'Agregar a la cuenta',
            icon: Icons.add_shopping_cart_rounded,
            primary: true,
            fontSize: 15.5,
            padding: const EdgeInsets.symmetric(vertical: 15),
            onPressed: _puedeAgregar ? _agregar : null,
          ),
        ],
      ),
    );
  }
}

class _TeclaOperacion extends StatelessWidget {
  const _TeclaOperacion({
    super.key,
    required this.label,
    required this.nombre,
    required this.onTap,
    this.semantica,
    this.activa = false,
    this.destacada = false,
    this.peligro = false,
  });

  final String label;
  final String nombre;
  final String? semantica;
  final VoidCallback? onTap;
  final bool activa;
  final bool destacada;
  final bool peligro;

  @override
  Widget build(BuildContext context) {
    final habilitado = onTap != null;
    final resaltada = activa || destacada;
    final ayuda = semantica ?? nombre;
    final gradiente = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: resaltada
          ? const [Color(0xFF3E646A), Color(0xFF23484E)]
          : const [Color(0xFF2A5056), Color(0xFF1A3A3F)],
    );
    final colorBorde = resaltada
        ? AppTheme.sand.withValues(alpha: 0.85)
        : peligro
        ? AppTheme.danger.withValues(alpha: 0.55)
        : AppTheme.glassBorder;
    final colorTexto = resaltada
        ? AppTheme.sand
        : peligro
        ? AppTheme.danger
        : AppTheme.sandLight;

    return Semantics(
      button: true,
      enabled: habilitado,
      label: ayuda,
      excludeSemantics: true,
      child: Tooltip(
        message: ayuda,
        child: Opacity(
          opacity: habilitado ? 1 : 0.42,
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              splashColor: AppTheme.accent.withValues(alpha: 0.16),
              highlightColor: AppTheme.accent.withValues(alpha: 0.08),
              child: Ink(
                height: 54,
                decoration: BoxDecoration(
                  gradient: gradiente,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colorBorde),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.18),
                      blurRadius: 6,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.0,
                        fontWeight: FontWeight.w800,
                        color: colorTexto,
                      ),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        nombre,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 9.5,
                          height: 1.0,
                          fontWeight: FontWeight.w700,
                          color: colorTexto.withValues(alpha: 0.82),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tecla extends StatelessWidget {
  const _Tecla({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final esBorrar = label == '⌫';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF1C3D42),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.glassBorder),
          ),
          child: esBorrar
              ? const Icon(
                  Icons.backspace_outlined,
                  size: 22,
                  color: AppTheme.sand,
                )
              : Text(
                  label,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.sandLight,
                  ),
                ),
        ),
      ),
    );
  }
}
