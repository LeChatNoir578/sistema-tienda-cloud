import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../config/app_settings.dart';
import '../config/screen_theme.dart';
import '../dialogs/subscription_modal.dart';
import '../models/asistente.dart';
import '../services/api_service.dart';
import '../services/assistant_bridge.dart';
import '../services/assistant_dispatcher.dart';
import '../theme/app_theme.dart';
import 'action_preview_card.dart';
import 'assistant_face.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/voice_record_button.dart';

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
  static const double _tamano = 54;
  static const String _prefsKey = 'assistant_bubble_pos';

  Offset _pos = const Offset(1, 0.72); // normalizado (0..1)
  Offset? _arrastre;
  bool _activo = false;

  @override
  void initState() {
    super.initState();
    AssistantBridge.instance.addListener(_reconstruir);
    ApiConfig.modeRevision.addListener(_reconstruir);
    _cargarPosicion();
  }

  @override
  void dispose() {
    AssistantBridge.instance.removeListener(_reconstruir);
    ApiConfig.modeRevision.removeListener(_reconstruir);
    super.dispose();
  }

  void _reconstruir() {
    if (mounted) setState(() {});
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

  Future<void> _abrir() async {
    final navigator = widget.navigatorKey.currentContext;
    if (navigator == null || AssistantBridge.instance.actual == null) {
      return;
    }
    if (ApiConfig.esSoloLectura) {
      // En solo lectura la IA invita a activar el plan en vez de abrirse.
      await SubscriptionModal.show(navigator);
      return;
    }
    setState(() => _activo = true);
    final tema =
        GlassThemeScope.maybeOf(navigator) ?? ScreenTheme.dashboardFallback;
    await showModalBottomSheet<void>(
      context: navigator,
      isScrollControlled: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (_) => GlassThemeScope(
        theme: tema,
        child: const _AsistenteSheet(),
      ),
    );
    if (mounted) setState(() => _activo = false);
  }

  @override
  Widget build(BuildContext context) {
    if (AssistantBridge.instance.actual == null) {
      return const SizedBox.shrink();
    }
    final size = MediaQuery.sizeOf(context);
    final acento = AppTheme.accentActual;
    final onAcento = AppTheme.onAccentActual;
    final actual =
        _arrastre ??
        Offset(
          _pos.dx <= 0.5 ? 12 : size.width - _tamano - 12,
          (_pos.dy * size.height).clamp(80.0, size.height - _tamano - 120),
        );

    return Stack(
      children: [
        Positioned(
          left: actual.dx,
          top: actual.dy,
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
                duration: const Duration(milliseconds: 180),
                width: _tamano,
                height: _tamano,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [acento, acento],
                  ),
                  border: Border.all(
                    color: _activo ? AppTheme.sand : AppTheme.glassBorder,
                    width: _activo ? 2.5 : 1,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x40000000),
                      blurRadius: 10,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Icon(Icons.auto_awesome, size: 26, color: onAcento),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Panel expandido del asistente: rostro minimalista, botón Hablar grande,
/// campo de texto compacto y confirmación editable de registros en ráfaga.
class _AsistenteSheet extends StatefulWidget {
  const _AsistenteSheet();

  @override
  State<_AsistenteSheet> createState() => _AsistenteSheetState();
}

class _AsistenteSheetState extends State<_AsistenteSheet> {
  final TextEditingController _texto = TextEditingController();
  bool _enviando = false;
  String _estadoVoz = 'inactivo';
  String? _error;
  List<AgentAction>? _lote;
  bool _guardandoLote = false;
  String? _errorLote;

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  String _tr(String es, String en, String ur) => switch (
    AppSettings.language
  ) {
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
    if (_error != null || _errorLote != null) {
      return AssistantFaceState.error;
    }
    if (_estadoVoz == 'escuchando') return AssistantFaceState.listening;
    if (_enviando || _guardandoLote || _estadoVoz == 'procesando') {
      return AssistantFaceState.thinking;
    }
    if (_lote != null) return AssistantFaceState.done;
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
        return _guardandoLote
            ? _tr('Guardando...', 'Saving...', 'محفوظ ہو رہا ہے...')
            : _tr('Pensando...', 'Thinking...', 'سوچ رہا ہوں...');
      case AssistantFaceState.done:
        return _tr(
          'Listo. Revisa y confirma los registros.',
          'Done. Review and confirm the records.',
          'تیار ہے۔ ریکارڈز دیکھ کر تصدیق کریں۔',
        );
      case AssistantFaceState.error:
        return _tr(
          'Algo salió mal. Intenta de nuevo.',
          'Something went wrong. Try again.',
          'کچھ غلط ہو گیا۔ دوبارہ کوشش کریں۔',
        );
      case AssistantFaceState.idle:
        return _tr(
          'Toca Hablar o escribe tu comando',
          'Tap Speak or type your command',
          'بولیں دبائیں یا اپنا حکم لکھیں',
        );
    }
  }

  /// Heurística ligera: varios números o separadores sugieren una lista.
  bool _pareceRafaga(String texto) {
    final numeros = RegExp(r'\d+').allMatches(texto).length;
    final palabras = RegExp(
      r'\b(?:un|una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce|quince|veinte)\b',
      caseSensitive: false,
    ).allMatches(texto).length;
    final separadores = RegExp(r'[,;]').allMatches(texto).length;
    return numeros + palabras >= 2 || separadores >= 1;
  }

  Future<void> _guardarLote(List<AgentAction> acciones) async {
    final contexto = AssistantBridge.instance.actual;
    if (contexto == null || acciones.isEmpty) return;
    setState(() {
      _guardandoLote = true;
      _errorLote = null;
    });
    try {
      final resultado = await contexto.api.confirmarAgenteVoz(acciones);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger.showSnackBar(SnackBar(content: Text(resultado.message)));
      contexto.refrescar();
    } on ApiException catch (error) {
      if (mounted) setState(() => _errorLote = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _errorLote = 'No se pudo guardar el lote.');
      }
    } finally {
      if (mounted) setState(() => _guardandoLote = false);
    }
  }

  Future<void> _enviar(String texto) async {
    final comando = texto.trim();
    final contexto = AssistantBridge.instance.actual;
    if (comando.isEmpty || _enviando || contexto == null) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _enviando = true;
      _error = null;
      _errorLote = null;
    });

    // Lista con varios ítems: primero se intenta el agente de ráfaga.
    if (_pareceRafaga(comando)) {
      try {
        final lote = await contexto.api.agenteVoz(comando);
        if (!mounted) return;
        if (lote.isNotEmpty) {
          _texto.clear();
          setState(() {
            _lote = lote;
            _errorLote = null;
            _enviando = false;
          });
          return;
        }
      } on ApiException catch (error) {
        if (error.statusCode == 402) {
          if (mounted) {
            setState(() {
              _error = error.message;
              _enviando = false;
            });
          }
          return;
        }
        // Otros fallos del agente: sigue el flujo normal del asistente.
      } catch (_) {
        // Continúa con el flujo tradicional.
      }
    }

    // En Comida o Ganado el comando lo ejecuta la pantalla correspondiente.
    final ejecutar = contexto.ejecutarComida ?? contexto.ejecutarGanado;
    if (ejecutar != null) {
      try {
        final respuesta = await ejecutar(comando);
        if (!mounted) return;
        _texto.clear();
        final messenger = ScaffoldMessenger.of(context);
        Navigator.of(context).pop();
        messenger.showSnackBar(SnackBar(content: Text(respuesta)));
      } on ApiException catch (error) {
        if (mounted) setState(() => _error = error.message);
      } catch (_) {
        if (mounted) {
          setState(() => _error = 'No se pudo ejecutar el comando.');
        }
      } finally {
        if (mounted) setState(() => _enviando = false);
      }
      return;
    }

    try {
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
      if (!mounted) return;
      _texto.clear();
      final messenger = ScaffoldMessenger.of(context);
      final requiereConfirmacion = respuesta.actions.any(
        (accion) => accion.requiresConfirmation,
      );

      await ejecutarAcciones(context, respuesta.actions);
      if (!mounted) return;

      if (!requiereConfirmacion) {
        Navigator.of(context).pop();
      }
      messenger.showSnackBar(SnackBar(content: Text(respuesta.reply)));
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo ejecutar el comando.');
    } finally {
      if (mounted) setState(() => _enviando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contexto = AssistantBridge.instance.actual;
    final size = MediaQuery.sizeOf(context);
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    final disponible = size.height - insets - 16;
    // Panel expandido (~70 % de la pantalla) que se encoge con el teclado.
    final alto = math.min(size.height * 0.70, math.max(220.0, disponible));

    return Padding(
      padding: EdgeInsets.fromLTRB(8, 0, 8, insets + 8),
      child: SizedBox(
        key: const ValueKey('assistant-panel'),
        height: alto,
        child: GlassContainer(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          borderRadius: 24,
          blur: 0,
          showShadow: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _titulo,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                  ),
                  GlassIconButton(
                    icon: Icons.close_rounded,
                    size: 48,
                    iconSize: 20,
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Expanded(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: AssistantFace(state: _faceState, size: 92),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _estadoTexto,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.mint,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (contexto != null)
                        VoiceRecordButton(
                          key: const ValueKey('assistant-hablar'),
                          api: contexto.api,
                          label: _hablarLabel,
                          destacado: true,
                          onEstado: (estado) {
                            if (!mounted) return;
                            setState(() {
                              _estadoVoz = estado;
                              if (estado == 'escuchando' ||
                                  estado == 'procesando') {
                                _error = null;
                              }
                            });
                          },
                          onText: _enviar,
                        ),
                      const SizedBox(height: 8),
                      GlassTextField(
                        key: const ValueKey('assistant-texto'),
                        controller: _texto,
                        hint: _placeholder,
                        icon: Icons.chat_bubble_outline_rounded,
                        textInputAction: TextInputAction.send,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        onSubmitted: _enviar,
                        suffix: GlassIconButton(
                          icon: _enviando
                              ? Icons.hourglass_top_rounded
                              : Icons.send_rounded,
                          size: 40,
                          iconSize: 18,
                          tooltip: 'Enviar',
                          onPressed: _enviando
                              ? null
                              : () => _enviar(_texto.text),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        GlassErrorBox(message: _error!),
                      ],
                      if (_lote != null) ...[
                        const SizedBox(height: 8),
                        ActionPreviewCard(
                          key: ObjectKey(_lote),
                          actions: _lote!,
                          guardando: _guardandoLote,
                          error: _errorLote,
                          onGuardar: _guardarLote,
                          onCancelar: () => setState(() {
                            _lote = null;
                            _errorLote = null;
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
