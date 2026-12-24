import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Estado visual del rostro minimalista del asistente.
enum AssistantFaceState { idle, listening, thinking, done, error }

/// Rostro minimalista del asistente: cinco expresiones (inactivo, escuchando,
/// pensando, listo y error), sin imágenes ni animaciones pesadas.
///
/// Pensado para móviles: un solo trazo personalizado y colores sólidos de la
/// paleta Black Chasm & Cautious Blue. Con [compact] se dibuja sin el círculo
/// contenedor para usarse dentro de la burbuja flotante; [accent] permite
/// usar el acento del giro activo (`effectiveBusinessMode`).
class AssistantFace extends StatefulWidget {
  const AssistantFace({
    super.key,
    required this.state,
    this.size = 92,
    this.accent,
    this.compact = false,
  });

  final AssistantFaceState state;
  final double size;

  /// Acento del giro activo; si falta se usa el acento de la app.
  final Color? accent;

  /// Rostro compacto sin círculo propio (para la burbuja en reposo).
  final bool compact;

  @override
  State<AssistantFace> createState() => _AssistantFaceState();
}

class _AssistantFaceState extends State<AssistantFace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulso = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    _actualizarPulso();
  }

  @override
  void didUpdateWidget(covariant AssistantFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      _actualizarPulso();
    }
  }

  void _actualizarPulso() {
    if (widget.state == AssistantFaceState.listening) {
      if (!_pulso.isAnimating) {
        _pulso.repeat(reverse: true);
      }
    } else {
      _pulso.stop();
      _pulso.value = 0;
    }
  }

  @override
  void dispose() {
    _pulso.dispose();
    super.dispose();
  }

  Color get _color => switch (widget.state) {
    AssistantFaceState.idle => widget.accent ?? AppTheme.mint,
    AssistantFaceState.listening => widget.accent ?? AppTheme.accentActual,
    AssistantFaceState.thinking => AppTheme.sand,
    AssistantFaceState.done => widget.accent ?? AppTheme.accentActual,
    AssistantFaceState.error => AppTheme.danger,
  };

  String get _semantica => switch (widget.state) {
    AssistantFaceState.idle => 'Asistente en espera',
    AssistantFaceState.listening => 'Asistente escuchando',
    AssistantFaceState.thinking => 'Asistente pensando',
    AssistantFaceState.done => 'Asistente listo',
    AssistantFaceState.error => 'Asistente con error',
  };

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final size = widget.size;

    if (widget.compact) {
      return Semantics(
        label: _semantica,
        liveRegion: true,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _AssistantFacePainter(state: widget.state, color: color),
          ),
        ),
      );
    }

    return Semantics(
      label: _semantica,
      liveRegion: true,
      child: AnimatedBuilder(
        animation: _pulso,
        builder: (context, _) {
          final escuchando = widget.state == AssistantFaceState.listening;
          final pulso = escuchando ? _pulso.value : 0.0;
          return AnimatedContainer(
            key: ValueKey<String>('assistant-face-${widget.state.name}'),
            duration: const Duration(milliseconds: 180),
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.16),
              border: Border.all(
                color: color.withValues(alpha: 0.78),
                width: 2,
              ),
              boxShadow: escuchando
                  ? [
                      BoxShadow(
                        color: color.withValues(alpha: 0.14 + 0.18 * pulso),
                        blurRadius: 8 + 10 * pulso,
                        spreadRadius: 1 + 2.5 * pulso,
                      ),
                    ]
                  : null,
            ),
            child: CustomPaint(
              painter: _AssistantFacePainter(state: widget.state, color: color),
            ),
          );
        },
      ),
    );
  }
}

class _AssistantFacePainter extends CustomPainter {
  const _AssistantFacePainter({required this.state, required this.color});

  final AssistantFaceState state;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final trazo = math.max(1.8, w * 0.048);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = trazo
      ..strokeCap = StrokeCap.round;
    final relleno = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final ojoIzq = Offset(w * 0.35, h * 0.41);
    final ojoDer = Offset(w * 0.65, h * 0.41);

    switch (state) {
      case AssistantFaceState.idle:
        final radio = w * 0.052;
        canvas.drawCircle(ojoIzq, radio, relleno);
        canvas.drawCircle(ojoDer, radio, relleno);
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(w * 0.5, h * 0.58),
            width: w * 0.30,
            height: h * 0.18,
          ),
          math.pi * 0.16,
          math.pi * 0.68,
          false,
          paint,
        );
      case AssistantFaceState.listening:
        canvas.drawOval(
          Rect.fromCenter(center: ojoIzq, width: w * 0.12, height: h * 0.15),
          relleno,
        );
        canvas.drawOval(
          Rect.fromCenter(center: ojoDer, width: w * 0.12, height: h * 0.15),
          relleno,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(w * 0.5, h * 0.64),
            width: w * 0.16,
            height: h * 0.19,
          ),
          relleno,
        );
      case AssistantFaceState.thinking:
        final radio = w * 0.045;
        canvas.drawCircle(
          ojoIzq.translate(w * 0.025, -h * 0.035),
          radio,
          relleno,
        );
        canvas.drawCircle(
          ojoDer.translate(w * 0.025, -h * 0.035),
          radio,
          relleno,
        );
        canvas.drawLine(
          Offset(w * 0.40, h * 0.64),
          Offset(w * 0.60, h * 0.62),
          paint,
        );
      case AssistantFaceState.done:
        final feliz = w * 0.075;
        canvas.drawArc(
          Rect.fromCenter(center: ojoIzq, width: feliz, height: feliz * 0.75),
          math.pi,
          math.pi,
          false,
          paint,
        );
        canvas.drawArc(
          Rect.fromCenter(center: ojoDer, width: feliz, height: feliz * 0.75),
          math.pi,
          math.pi,
          false,
          paint,
        );
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(w * 0.5, h * 0.57),
            width: w * 0.34,
            height: h * 0.22,
          ),
          math.pi * 0.12,
          math.pi * 0.76,
          false,
          paint,
        );
      case AssistantFaceState.error:
        final radio = w * 0.045;
        canvas.drawCircle(ojoIzq, radio, relleno);
        canvas.drawCircle(ojoDer, radio, relleno);
        canvas.drawArc(
          Rect.fromCenter(
            center: Offset(w * 0.5, h * 0.72),
            width: w * 0.28,
            height: h * 0.16,
          ),
          math.pi * 1.16,
          math.pi * 0.68,
          false,
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _AssistantFacePainter oldDelegate) =>
      oldDelegate.state != state || oldDelegate.color != color;
}
