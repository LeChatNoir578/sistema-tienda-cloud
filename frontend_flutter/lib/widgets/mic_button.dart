import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../theme/app_theme.dart';
import '../utils/voice_input.dart';
import 'glass_container.dart';

/// Micrófono pequeño para dictar dentro de un campo de texto.
class MicButton extends StatefulWidget {
  const MicButton({super.key, required this.onText, this.size = 34});

  final ValueChanged<String> onText;
  final double size;

  @override
  State<MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<MicButton> {
  late final VoiceInput _voz;
  bool _escuchando = false;

  @override
  void initState() {
    super.initState();
    _voz = VoiceInput(
      onTexto: widget.onText,
      onFinal: widget.onText,
      onEnd: () {
        if (mounted) {
          setState(() => _escuchando = false);
        }
      },
      onError: (mensaje) {
        if (!mounted) {
          return;
        }
        setState(() => _escuchando = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(mensaje)));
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
      if (mounted) setState(() => _escuchando = false);
      return;
    }
    await _voz.start(
      idioma: switch (AppSettings.language) {
        'en' => 'en-US',
        'ur' => 'ur-PK',
        _ => 'es-MX',
      },
    );
    if (mounted) setState(() => _escuchando = _voz.escuchando);
  }

  @override
  Widget build(BuildContext context) {
    return GlassIconButton(
      icon: _escuchando ? Icons.stop_rounded : Icons.mic_rounded,
      size: widget.size,
      iconSize: widget.size * 0.5,
      color: voiceSupported ? AppTheme.sand : AppTheme.mint,
      tooltip: _escuchando ? 'Detener dictado' : 'Dictar',
      onPressed: _alternar,
    );
  }
}
