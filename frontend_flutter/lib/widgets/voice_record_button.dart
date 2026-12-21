import 'dart:async';

import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/audio_recorder.dart';
import '../utils/voice_input.dart';
import 'glass_container.dart';

/// Botón de dictado: graba audio corto (MediaRecorder), lo transcribe con el
/// backend (Groq Whisper) y entrega el texto.
///
/// - Límite de seguridad de 15 segundos.
/// - Sin conexión cae al dictado nativo del navegador (si existe).
/// - En modo compacto es sólo el ícono del micrófono.
class VoiceRecordButton extends StatefulWidget {
  const VoiceRecordButton({
    super.key,
    required this.api,
    required this.onText,
    this.compact = false,
    this.label = 'Dictar',
    this.onEstado,
  });

  final ApiService api;
  final ValueChanged<String> onText;
  final bool compact;
  final String label;

  /// Avisa el estado: 'escuchando', 'procesando' o 'inactivo'.
  final ValueChanged<String>? onEstado;

  @override
  State<VoiceRecordButton> createState() => _VoiceRecordButtonState();
}

class _VoiceRecordButtonState extends State<VoiceRecordButton> {
  final AudioRecorder _grabador = AudioRecorder();

  Timer? _reloj;
  Timer? _limite;
  VoiceInput? _nativo;

  bool _grabando = false;
  bool _procesando = false;
  int _segundos = 0;

  static const int _maxSegundos = 15;

  String get _idioma => switch (AppSettings.language) {
    'en' => 'en',
    'ur' => 'ur',
    _ => 'es',
  };

  String get _idiomaNativo => switch (AppSettings.language) {
    'en' => 'en-US',
    'ur' => 'ur-PK',
    _ => 'es-MX',
  };

  @override
  void initState() {
    super.initState();
    // Auto-detención tras ~2 s de silencio luego de hablar.
    _grabador.onSilence = () {
      if (mounted && _grabando) {
        _detener();
      }
    };
  }

  @override
  void dispose() {
    _reloj?.cancel();
    _limite?.cancel();
    _nativo?.dispose();
    _grabador.dispose();
    super.dispose();
  }

  void _avisar(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  Future<void> _iniciar() async {
    if (_procesando) return;
    final ok = await _grabador.start();
    if (!mounted) return;
    if (!ok) {
      _avisar('Activa el permiso de micrófono en tu navegador para dictar.');
      return;
    }
    setState(() {
      _grabando = true;
      _segundos = 0;
    });
    widget.onEstado?.call('escuchando');
    _reloj = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _segundos += 1);
    });
    _limite = Timer(const Duration(seconds: _maxSegundos), _detener);
  }

  Future<void> _detener() async {
    if (!_grabando) return;
    _reloj?.cancel();
    _limite?.cancel();
    setState(() {
      _grabando = false;
      _procesando = true;
    });
    widget.onEstado?.call('procesando');

    final bytes = await _grabador.stop();
    if (!mounted) return;

    if (bytes == null || bytes.isEmpty) {
      setState(() => _procesando = false);
      _avisar('No se escuchó nada. Intenta de nuevo.');
      return;
    }

    try {
      final texto = await widget.api.transcribirAudio(
        bytes,
        language: _idioma,
        nombreArchivo: 'dictado.$audioExtension',
      );
      if (!mounted) return;
      if (texto.trim().isEmpty) {
        _avisar('No se entendió el audio. Intenta de nuevo.');
      } else {
        widget.onText(texto.trim());
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      // Sin internet / servidor dormido: respaldo con el dictado nativo.
      if ((error.statusCode == 408 ||
              error.statusCode == 502 ||
              error.statusCode == 503 ||
              error.statusCode == 504) &&
          voiceSupported) {
        _avisar('Sin conexión al dictado: usando el micrófono del navegador.');
        await _usarNativo();
      } else {
        _avisar(error.message);
      }
    } catch (_) {
      if (mounted) {
        _avisar('No se pudo dictar. Intenta de nuevo.');
      }
    } finally {
      if (mounted) {
        setState(() => _procesando = false);
        widget.onEstado?.call('inactivo');
      }
    }
  }

  Future<void> _usarNativo() async {
    final nativo = VoiceInput(
      onTexto: (_) {},
      onFinal: (texto) {
        if (texto.trim().isNotEmpty) widget.onText(texto.trim());
      },
      onError: _avisar,
    );
    _nativo?.dispose();
    _nativo = nativo;
    await nativo.start(idioma: _idiomaNativo);
  }

  @override
  Widget build(BuildContext context) {
    final etiqueta = _procesando
        ? 'Procesando...'
        : _grabando
        ? 'Detener y procesar ($_segundos s)'
        : widget.label;
    final icono = _procesando
        ? Icons.hourglass_top_rounded
        : _grabando
        ? Icons.stop_rounded
        : Icons.mic_rounded;
    final activo = _grabando || _procesando;
    final onTap = _procesando
        ? null
        : _grabando
        ? _detener
        : _iniciar;

    if (widget.compact) {
      return GlassIconButton(
        icon: icono,
        size: 34,
        iconSize: 17,
        color: _grabando ? AppTheme.danger : AppTheme.sand,
        tooltip: etiqueta,
        onPressed: onTap,
      );
    }

    return GlassContainer(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderRadius: 14,
      blur: 0,
      showShadow: false,
      borderColor: _grabando ? AppTheme.danger : AppTheme.glassBorder,
      gradient: LinearGradient(
        colors: _grabando
            ? [
                AppTheme.danger.withValues(alpha: 0.22),
                AppTheme.danger.withValues(alpha: 0.10),
              ]
            : const [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icono,
            size: 20,
            color: _grabando ? AppTheme.danger : AppTheme.sand,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              etiqueta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: activo ? AppTheme.ivory : AppTheme.sand,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
