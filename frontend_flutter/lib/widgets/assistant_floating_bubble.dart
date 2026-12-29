import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../config/screen_theme.dart';
import '../dialogs/subscription_modal.dart';
import '../models/asistente.dart';
import '../services/api_service.dart';
import '../services/assistant_bridge.dart';
import '../services/assistant_dispatcher.dart';
import '../services/category_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/voice_record_button.dart';
import 'action_preview_card.dart';
import 'assistant_face.dart';

/// Burbuja flotante global del asistente (arrastrable, con snap a los bordes).
///
/// Vive sobre el Navigator (MaterialApp.builder) y sólo se muestra cuando una
/// pantalla registró su contexto en [AssistantBridge].
class AssistantFloatingBubble extends StatefulWidget {
  const AssistantFloatingBubble({super.key, required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<AssistantFloatingBubble> createState() =>
      _AssistantFloatingBubbleState();
}

class _AssistantFloatingBubbleState extends State<AssistantFloatingBubble> {
  static const double _tamano = 56;
  static const String _prefsKey = 'assistant_bubble_pos';

  Offset _pos = const Offset(1, 0.72); // normalizado (0..1)
  Offset? _arrastre;
  bool _activo = false;
  bool _mostrarExpandido = false;
  bool _reconstruccionPendiente = false;
  final GlobalKey<VoiceRecordButtonState> _vozKey =
      GlobalKey<VoiceRecordButtonState>();

  /// Contexto dentro del Navigator (para diálogos) desde el overlay.
  BuildContext get _contextoNav =>
      widget.navigatorKey.currentContext ?? context;

  void _alternarVoz() => _vozKey.currentState?.alternar();

  @override
  void initState() {
    super.initState();
    AssistantBridge.instance.addListener(_reconstruir);
    ApiConfig.modeRevision.addListener(_reconstruir);
    _campoTexto.addListener(_alinearScrollInput);
    _cargarPosicion();
  }

  @override
  void dispose() {
    AssistantBridge.instance.removeListener(_reconstruir);
    ApiConfig.modeRevision.removeListener(_reconstruir);
    _campoTexto.removeListener(_alinearScrollInput);
    _campoTexto.dispose();
    _texto.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Al enfocar el input, baja la lista de mensajes al último turno.
  void _alinearScrollInput() {
    if (!_campoTexto.hasFocus) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _reconstruir() {
    if (!mounted) return;
    // `registrar`/`desregistrar` y ocultar/mostrar ocurren al montar o
    // desmontar diálogos (árbol bloqueado): difiere el rebuild al fin del frame.
    final fase = SchedulerBinding.instance.schedulerPhase;
    if (fase == SchedulerPhase.idle ||
        fase == SchedulerPhase.postFrameCallbacks) {
      _actualizarVisibilidad();
      return;
    }
    if (_reconstruccionPendiente) return;
    _reconstruccionPendiente = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _reconstruccionPendiente = false;
      if (mounted) _actualizarVisibilidad();
    });
  }

  void _actualizarVisibilidad() {
    setState(() {
      if (AssistantBridge.instance.actual == null ||
          AssistantBridge.instance.burbujaOculta) {
        _activo = false;
        _mostrarExpandido = false;
      }
    });
  }

  Future<void> _cargarPosicion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final guardado = prefs.getString(_prefsKey);
      if (guardado != null && guardado.contains(',')) {
        final partes = guardado.split(',');
        final pos = Offset(double.parse(partes[0]), double.parse(partes[1]));
        if (mounted) setState(() => _pos = pos);
      }
    } catch (_) {
      // Posición por defecto.
    }
  }

  Future<void> _guardarPosicion() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, '${_pos.dx},${_pos.dy}');
    } catch (_) {
      // Sin storage se queda en memoria.
    }
  }

  void _abrir() {
    if (AssistantBridge.instance.actual == null) return;
    // Vista previa/plan vencido: el círculo sí se abre (solo lectura IA);
    // el backend responde 402 al confirmar y se muestra SubscriptionModal.
    setState(() {
      _activo = true;
      _mostrarExpandido = true;
    });
  }

  void _cerrar() {
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _activo = false);
    Future<void>.delayed(const Duration(milliseconds: 270), () {
      if (mounted && !_activo) {
        setState(() => _mostrarExpandido = false);
      }
    });
  }

  final TextEditingController _texto = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _campoTexto = FocusNode();

  final List<_Turno> _turnos = [];
  final List<Map<String, String>> _historial = [];

  bool _enviando = false;
  String _estadoVoz = 'inactivo';
  String? _error;
  List<AgentAction>? _accionesPendientes;
  bool _guardando = false;
  String? _errorAcciones;
  bool _estadoExito = false;
  bool _necesitaAclaracion = false;

  String _tr(String es, String en, String ur) => switch (AppSettings.language) {
    'en' => en,
    'ur' => ur,
    _ => es,
  };

  String get _titulo => _tr('Asistente', 'Assistant', 'اسسٹنٹ');

  String get _placeholder => _tr(
    'Escribe o dicta tu comando...',
    'Type or dictate your command...',
    'اپنا حکم لکھیں یا بولیں...',
  );

  String get _hablarLabel => _tr('Hablar', 'Speak', 'بولیں');

  AssistantFaceState get _faceState {
    if (_error != null || _errorAcciones != null) {
      return AssistantFaceState.error;
    }
    if (_estadoVoz == 'escuchando') return AssistantFaceState.listening;
    if (_enviando || _guardando || _estadoVoz == 'procesando') {
      return AssistantFaceState.thinking;
    }
    if (_accionesPendientes != null && _accionesPendientes!.isNotEmpty) {
      return AssistantFaceState.done;
    }
    if (_estadoExito && !_necesitaAclaracion) return AssistantFaceState.done;
    return AssistantFaceState.idle;
  }

  String get _estadoTexto {
    switch (_faceState) {
      case AssistantFaceState.listening:
        return _tr(
          'Escuchando... toca de nuevo para terminar',
          'Listening... tap again to finish',
          'سن رہا ہوں... ختم کرنے کے لیے دوبارہ دبائیں',
        );
      case AssistantFaceState.thinking:
        return _guardando
            ? _tr('Guardando...', 'Saving...', 'محفوظ ہو رہا ہے...')
            : _tr('Pensando...', 'Thinking...', 'سوچ رہا ہوں...');
      case AssistantFaceState.done:
        if (_accionesPendientes != null && _accionesPendientes!.isNotEmpty) {
          return _tr(
            'Listo. Revisa y confirma las acciones.',
            'Done. Review and confirm the actions.',
            'تیار ہے۔ اقدامات دیکھ کر تصدیق کریں۔',
          );
        }
        return _tr('Listo.', 'Done.', 'ہو گیا۔');
      case AssistantFaceState.error:
        return _tr(
          'Algo salió mal. Intenta de nuevo.',
          'Something went wrong. Try again.',
          'کچھ غلط ہو گیا۔ دوبارہ کوشش کریں۔',
        );
      case AssistantFaceState.idle:
        if (_necesitaAclaracion) {
          return _tr(
            'Necesito un poco más de detalle.',
            'I need a little more detail.',
            'مجھے تھوڑی مزید تفصیل چاہیے۔',
          );
        }
        return _tr(
          'Toca Hablar o escribe tu comando',
          'Tap Speak or type your command',
          'بولیں دبائیں یا اپنا حکم لکھیں',
        );
    }
  }

  void _scrollAlFinal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  String _formatearResultado(dynamic valor) {
    if (valor == null) return '—';
    if (valor is num) {
      final numero = valor.toDouble();
      if (!numero.isFinite) return valor.toString();
      if ((numero - numero.roundToDouble()).abs() < 1e-9) {
        return numero.toInt().toString();
      }
      return numero
          .toStringAsFixed(4)
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return valor.toString();
  }

  Future<void> _confirmar(List<AgentAction> acciones) async {
    final contexto = AssistantBridge.instance.actual;
    if (contexto == null || acciones.isEmpty) return;
    setState(() {
      _guardando = true;
      _errorAcciones = null;
      _error = null;
    });
    try {
      final resultado = await contexto.api
          .confirmarAgenteVoz(acciones)
          .timeout(const Duration(seconds: 20));
      if (!mounted) return;
      // Si el usuario canceló la espera manualmente, no aplicar el resultado.
      if (!_guardando) return;
      if (acciones.any((accion) => accion.type == 'create_category')) {
        // Refresca el catálogo de categorías/filtros al instante para que la
        // nueva categoría aparezca sin recargar la página.
        await CategoryService.instance.refrescar(contexto.api);
        if (!mounted) return;
      }
      if (!_guardando) return;
      final messenger = ScaffoldMessenger.of(context);
      _accionesPendientes = null;
      _cerrar();
      messenger.showSnackBar(SnackBar(content: Text(resultado.message)));
      contexto.refrescar();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (!_guardando) return; // cancelado manualmente
      if (error.statusCode == 402) {
        _cerrar();
        await SubscriptionModal.show(_contextoNav, api: contexto.api);
        return;
      }
      setState(() {
        _errorAcciones = error.message;
      });
    } on TimeoutException {
      if (!mounted) return;
      if (!_guardando) return; // cancelado manualmente
      setState(() {
        _errorAcciones = _tr(
          'Tardó demasiado en guardar (20s). Revisa tu conexión e intenta de nuevo.',
          'Saving took too long (20s). Check your connection and try again.',
          'محفوظ کرنے میں بہت وقت لگا (20 سیکنڈ)۔ کنکشن چیک کریں اور دوبارہ کوشش کریں۔',
        );
      });
    } catch (error) {
      if (mounted && _guardando) {
        setState(() {
          _errorAcciones = error.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  /// Flujo anterior (pantallas de Comida/Ganado/Ferretería o
  /// `/assistant/command`) como respaldo si `/voice/agent` no está disponible.
  Future<bool> _intentarFlujoLegado(
    String comando,
    AssistantContexto contexto,
  ) async {
    // El formulario/diálogo externo vive en el Navigator raíz, debajo de
    // la burbuja: se encoge primero para no tapar su contenido.
    _cerrar();
    try {
      final ejecutar =
          contexto.ejecutarComida ??
          contexto.ejecutarGanado ??
          contexto.ejecutarHardware;
      if (ejecutar != null) {
        final respuesta = await ejecutar(comando);
        if (!mounted) return true;
        _texto.clear();
        final messenger = ScaffoldMessenger.of(context);
        _cerrar();
        messenger.showSnackBar(SnackBar(content: Text(respuesta)));
        return true;
      }

      final carrito = contexto.cuenta.items
          .map(
            (item) => {
              'name': item.producto.nombre,
              'quantity': item.cantidad,
              'price': item.producto.precioVenta,
            },
          )
          .toList();
      final respuesta = await contexto.api.comandoAsistente(
        comando,
        modo: contexto.modo,
        carrito: carrito,
      );
      if (!mounted) return true;
      _texto.clear();
      final messenger = ScaffoldMessenger.of(context);
      final requiereConfirmacion = respuesta.actions.any(
        (accion) => accion.requiresConfirmation,
      );

      await ejecutarAcciones(_contextoNav, respuesta.actions);
      if (!mounted) return true;
      if (!requiereConfirmacion) {
        _cerrar();
      }
      messenger.showSnackBar(SnackBar(content: Text(respuesta.reply)));
      return true;
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
      return true;
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _tr(
            'No se pudo ejecutar el comando.',
            'The command could not be run.',
            'حکم نہیں چل سکا۔',
          ),
        );
      }
      return true;
    }
  }

  Future<void> _enviar(String texto) async {
    final comando = texto.trim();
    final contexto = AssistantBridge.instance.actual;
    if (comando.isEmpty || _enviando || contexto == null) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final historialEnvio = List<Map<String, String>>.from(_historial);

    setState(() {
      _enviando = true;
      _error = null;
      _errorAcciones = null;
      _estadoExito = false;
      _necesitaAclaracion = false;
      _accionesPendientes = null;
      _turnos.add(_Turno(esUsuario: true, texto: comando));
    });
    _scrollAlFinal();

    try {
      final respuesta = await contexto.api.agenteConversacional(
        comando,
        history: historialEnvio,
      );
      if (!mounted) return;
      _texto.clear();

      final calculos = respuesta.actions
          .where(
            (a) =>
                a.type == 'calculate' &&
                (a.result != null || (a.expression ?? '').isNotEmpty),
          )
          .toList();
      final consultas = respuesta.actions
          .where((a) => a.type == 'query_summary')
          .toList();
      final escrituras = respuesta.actions
          .where((a) => a.type != 'calculate' && a.type != 'query_summary')
          .toList();

      final reply = respuesta.reply.trim();
      final extras = <String>[];
      for (final consulta in consultas) {
        final resultado = (consulta.result ?? '').toString().trim();
        if (resultado.isNotEmpty && !reply.contains(resultado)) {
          extras.add(resultado);
        }
      }
      final textoAsistente = [
        if (reply.isNotEmpty) reply,
        ...extras,
      ].join('\n').trim();

      final resumenCalculo =
          calculos.length == 1 && calculos.first.result != null
          ? '${calculos.first.expression} = '
                '${_formatearResultado(calculos.first.result)}'
          : null;
      final ocultarPorCalculo =
          calculos.isNotEmpty &&
          escrituras.isEmpty &&
          consultas.isEmpty &&
          resumenCalculo != null &&
          textoAsistente == resumenCalculo;

      final mostrarTexto =
          !ocultarPorCalculo && (textoAsistente.isNotEmpty || calculos.isEmpty);

      setState(() {
        if (mostrarTexto) {
          _turnos.add(
            _Turno(
              esUsuario: false,
              texto: textoAsistente.isNotEmpty
                  ? textoAsistente
                  : _tr(
                      'No detecté ninguna acción. ¿Puedes darme más detalle?',
                      "I didn't detect any action. Can you give me more detail?",
                      'مجھے کوئی اقدام نہیں ملا۔ کیا آپ مزید تفصیل بتا سکتے ہیں؟',
                    ),
            ),
          );
        }
        if (calculos.isNotEmpty) {
          _turnos.add(_Turno(esUsuario: false, calculos: calculos));
        }
        if (escrituras.isNotEmpty) {
          _accionesPendientes = escrituras;
        }
        _enviando = false;
        _estadoExito = true;
        _necesitaAclaracion = respuesta.needsClarification;
      });

      _historial.add({'role': 'user', 'content': comando});
      _historial.add({
        'role': 'assistant',
        'content': textoAsistente.isNotEmpty
            ? textoAsistente
            : (resumenCalculo ?? 'OK'),
      });
      if (_historial.length > 12) {
        _historial.removeRange(0, _historial.length - 12);
      }
      _scrollAlFinal();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 402) {
        setState(() {
          _enviando = false;
          _error = error.message;
        });
        _cerrar();
        await SubscriptionModal.show(_contextoNav, api: contexto.api);
        return;
      }
      final puedeRespaldar =
          error.statusCode == 404 ||
          error.statusCode == 405 ||
          error.statusCode == 408 ||
          error.statusCode >= 500;
      if (puedeRespaldar) {
        final manejado = await _intentarFlujoLegado(comando, contexto);
        if (manejado) {
          if (mounted) setState(() => _enviando = false);
          return;
        }
      }
      if (mounted) {
        setState(() {
          _enviando = false;
          _error = error.message;
        });
      }
    } catch (_) {
      if (!mounted) return;
      final manejado = await _intentarFlujoLegado(comando, contexto);
      if (manejado) {
        if (mounted) setState(() => _enviando = false);
        return;
      }
      if (mounted) {
        setState(() {
          _enviando = false;
          _error = _tr(
            'No se pudo entender el mensaje. Intenta de nuevo.',
            'The message could not be understood. Try again.',
            'پیغام سمجھ نہیں آیا۔ دوبارہ کوشش کریں۔',
          );
        });
      }
    }
  }

  /// Contenido bajo el círculo grande: estado, historial corto, acciones,
  /// dictado y texto. Sin BottomSheet ni BackdropFilter (fluidez en 4 GB).
  Widget _buildExpandido({
    required Size size,
    required double diametro,
    required double insets,
  }) {
    final contexto = AssistantBridge.instance.actual;
    final acento = AppTheme.accentActual;
    final escuchando = _estadoVoz == 'escuchando';
    final tecladoAbierto = insets > 0;
    // Con teclado abierto se reduce la carita para liberar espacio vertical.
    final diametroVisible = tecladoAbierto
        ? (diametro * 0.52).clamp(120.0, 180.0)
        : diametro;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      // El input de abajo se ajusta con el teclado (viewInsets); la
      // lista de mensajes usa Expanded, así el bloque de escritura no
      // queda tapado en móvil.
      padding: EdgeInsets.zero,
      child: SafeArea(
        child: Padding(
          key: const ValueKey('assistant-panel'),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  GlassIconButton(
                    key: const ValueKey('assistant-close'),
                    icon: Icons.close_rounded,
                    size: 40,
                    iconSize: 19,
                    tooltip: 'Cerrar',
                    onPressed: _cerrar,
                  ),
                ],
              ),
              Center(
                child: Semantics(
                  button: true,
                  label: escuchando
                      ? _tr(
                          'Detener dictado',
                          'Stop dictation',
                          'بولنا بند کریں',
                        )
                      : _titulo,
                  child: GestureDetector(
                    key: const ValueKey('assistant-circle-expandido'),
                    onTap: _alternarVoz,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOutCubic,
                      width: diametroVisible,
                      height: diametroVisible,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF132E32), Color(0xFF334B51)],
                        ),
                        border: Border.all(
                          color: acento,
                          width: escuchando ? 3.2 : 2.4,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: acento.withValues(
                              alpha: escuchando ? 0.45 : 0.28,
                            ),
                            blurRadius: escuchando ? 28 : 18,
                            offset: const Offset(0, 6),
                          ),
                          const BoxShadow(
                            color: Color(0x40000000),
                            blurRadius: 22,
                            offset: Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Center(
                        child: AssistantFace(
                          state: _faceState,
                          size: diametroVisible * 0.64,
                          accent: acento,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _estadoTexto,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.calmingSpace,
                ),
              ),
              const SizedBox(height: 6),
              // Lista de mensajes/productos con scroll propio (nunca desborda).
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_turnos.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Text(
                            _tr(
                              'Pregúntame precios, ventas, stock o pídeme '
                                  'varias cosas en una sola frase.',
                              'Ask me prices, sales, stock or give me several '
                                  'requests in one sentence.',
                              'مجھ سے قیمتیں، فروخت، اسٹاک پوچھیں یا ایک ہی '
                                  'جملے میں کئی کام دیں۔',
                            ),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.3,
                              color: AppColors.calmingSpace.withValues(
                                alpha: 0.9,
                              ),
                            ),
                          ),
                        ),
                      for (final turno in _turnos) _construirTurno(turno),
                      if (_accionesPendientes != null) ...[
                        const SizedBox(height: 6),
                        ActionPreviewCard(
                          key: ObjectKey(_accionesPendientes),
                          actions: _accionesPendientes!,
                          guardando: _guardando,
                          error: _errorAcciones,
                          onGuardar: _confirmar,
                          onCancelar: () => setState(() {
                            if (_guardando) {
                              // Aborta la espera manualmente; conserva la lista
                              // para que el usuario pueda reintentar.
                              _guardando = false;
                              _errorAcciones = _tr(
                                'Guardado cancelado. Puedes intentar de nuevo.',
                                'Save cancelled. You can try again.',
                                'محفوظ کرنا منسوخ ہوا۔ آپ دوبارہ کوشش کر سکتے ہیں۔',
                              );
                            } else {
                              _accionesPendientes = null;
                              _errorAcciones = null;
                              _estadoExito = false;
                            }
                          }),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        GlassErrorBox(message: _error!),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              if (contexto != null)
                KeyedSubtree(
                  key: const ValueKey('assistant-hablar'),
                  child: VoiceRecordButton(
                    key: _vozKey,
                    api: contexto.api,
                    label: _hablarLabel,
                    destacado: true,
                    onEstado: (estado) {
                      if (!mounted) return;
                      setState(() {
                        _estadoVoz = estado;
                        if (estado == 'escuchando' || estado == 'procesando') {
                          _error = null;
                        }
                      });
                    },
                    onText: _enviar,
                  ),
                ),
              const SizedBox(height: 6),
              // Barra de input SIEMPRE al final de la Column (sobre el
              // teclado). SafeArea(top: false) + padding con el inset del
              // teclado para que el input nunca quede tapado en móvil.
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).viewInsets.bottom,
                  ),
                  child: GlassTextField(
                    key: const ValueKey('assistant-texto'),
                    controller: _texto,
                    focusNode: _campoTexto,
                    hint: _placeholder,
                    icon: Icons.chat_bubble_outline_rounded,
                    textInputAction: TextInputAction.send,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    onSubmitted: _enviar,
                    suffix: GlassIconButton(
                      icon: _enviando
                          ? Icons.hourglass_top_rounded
                          : Icons.send_rounded,
                      size: 38,
                      iconSize: 18,
                      tooltip: 'Enviar',
                      onPressed: _enviando ? null : () => _enviar(_texto.text),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _construirTurno(_Turno turno) {
    if (turno.calculos.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final calculo in turno.calculos)
            Container(
              key: const ValueKey('assistant-calc-result'),
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.accentActual.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppTheme.accentActual.withValues(alpha: 0.55),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if ((calculo.expression ?? '').trim().isNotEmpty)
                    Text(
                      calculo.expression!.trim(),
                      key: const ValueKey('assistant-calc-expression'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.mint,
                      ),
                    ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _formatearResultado(calculo.result),
                      key: const ValueKey('assistant-calc-value'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 36,
                        height: 1.05,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.5,
                        color: AppTheme.accentActual,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    final esUsuario = turno.esUsuario;
    final anchoMax = MediaQuery.sizeOf(context).width * 0.78;
    return Align(
      alignment: esUsuario
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        key: ValueKey(esUsuario ? 'assistant-turn-user' : 'assistant-turn-bot'),
        constraints: BoxConstraints(maxWidth: anchoMax),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: esUsuario
              ? AppTheme.accentActual.withValues(alpha: 0.16)
              : const Color(0xB3132E32),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: esUsuario
                ? AppTheme.accentActual.withValues(alpha: 0.48)
                : AppTheme.glassBorder,
          ),
        ),
        child: Text(
          turno.texto,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.28,
            fontWeight: esUsuario ? FontWeight.w600 : FontWeight.normal,
            color: AppTheme.ivory,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AssistantBridge.instance.actual == null ||
        AssistantBridge.instance.burbujaOculta) {
      return const SizedBox.shrink();
    }
    final size = MediaQuery.sizeOf(context);
    final acento = AppTheme.accentActual;
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    // Círculo grande: 260–300 px según el lado menor (tope adaptable).
    final diametro = (math.min(size.width, size.height) * 0.68).clamp(
      240.0,
      300.0,
    );
    final contextoNav = widget.navigatorKey.currentContext;
    final tema = contextoNav == null
        ? ScreenTheme.dashboardFallback
        : (GlassThemeScope.maybeOf(contextoNav) ??
              ScreenTheme.dashboardFallback);
    final actual =
        _arrastre ??
        Offset(
          _pos.dx <= 0.5 ? 12 : size.width - _tamano - 12,
          (_pos.dy * size.height).clamp(80.0, size.height - _tamano - 120),
        );

    return Stack(
      children: [
        // Fondo oscurecido (sin BackdropFilter): tocar fuera cierra.
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_activo,
            child: AnimatedOpacity(
              opacity: _activo ? 1 : 0,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: GestureDetector(
                key: const ValueKey('assistant-backdrop'),
                onTap: _cerrar,
                child: Container(color: Colors.black54),
              ),
            ),
          ),
        ),
        // Círculo expandido al centro con el rostro protagonista.
        if (_mostrarExpandido)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_activo,
              child: AnimatedOpacity(
                opacity: _activo ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                child: AnimatedScale(
                  scale: _activo ? 1 : 0.92,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.center,
                  child: GlassThemeScope(
                    theme: tema,
                    // La burbuja vive sobre el Navigator: el Overlay local
                    // da ancestro a Tooltip/diálogos del contenido expandido.
                    child: Overlay(
                      initialEntries: [
                        OverlayEntry(
                          builder: (context) => Material(
                            type: MaterialType.transparency,
                            child: _buildExpandido(
                              size: size,
                              diametro: diametro,
                              insets: insets,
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
        // Burbuja pequeña en el borde (se encoge al expandir).
        Positioned(
          left: actual.dx,
          top: actual.dy,
          child: IgnorePointer(
            ignoring: _activo,
            child: AnimatedScale(
              scale: _activo ? 0 : 1,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: GestureDetector(
                onTap: _abrir,
                onPanStart: (_) => setState(() => _arrastre = actual),
                onPanUpdate: (detalle) {
                  setState(() {
                    _arrastre = Offset(
                      (_arrastre!.dx + detalle.delta.dx).clamp(
                        6.0,
                        size.width - _tamano - 6,
                      ),
                      (_arrastre!.dy + detalle.delta.dy).clamp(
                        70.0,
                        size.height - _tamano - 90,
                      ),
                    );
                  });
                },
                onPanEnd: (_) {
                  final soltado = _arrastre ?? actual;
                  setState(() {
                    _pos = Offset(
                      soltado.dx + _tamano / 2 < size.width / 2 ? 0 : 1,
                      (soltado.dy / size.height).clamp(0.0, 1.0),
                    );
                    _arrastre = null;
                  });
                  _guardarPosicion();
                },
                child: Semantics(
                  button: true,
                  label: 'Asistente',
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOutCubic,
                    width: _tamano,
                    height: _tamano,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppTheme.velvetBlack.withValues(alpha: 0.94),
                      border: Border.all(color: acento, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: acento.withValues(alpha: 0.24),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                        const BoxShadow(
                          color: Color(0x40000000),
                          blurRadius: 8,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Center(
                      child: AssistantFace(
                        key: const ValueKey('assistant-bubble-face'),
                        state: AssistantFaceState.idle,
                        size: 38,
                        accent: acento,
                        compact: true,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Turno {
  const _Turno({
    required this.esUsuario,
    this.texto = '',
    this.calculos = const <AgentAction>[],
  });

  final bool esUsuario;
  final String texto;
  final List<AgentAction> calculos;
}
