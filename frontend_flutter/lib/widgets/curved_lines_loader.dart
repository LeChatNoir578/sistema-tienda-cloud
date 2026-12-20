import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Indicador de carga con líneas paralelas formando una curva en "S".
///
/// - 8 a 10 líneas paralelas dibujadas con [CustomPainter].
/// - Un único [AnimationController] en bucle: pulso luminoso que recorre las
///   líneas y una ondulación muy leve (1–2 px con `sin`).
/// - Aislado con [RepaintBoundary]; sin BackdropFilter ni imágenes.
class CurvedLinesLoader extends StatefulWidget {
  const CurvedLinesLoader({
    super.key,
    this.width = 150,
    this.height = 70,
    this.lineCount = 9,
    this.lineColor = const Color(0xFFB08D57),
    this.highlightColor = const Color(0xFFD8BCA8),
    this.baseColor = const Color(0xFF4A3D29),
  });

  final double width;
  final double height;
  final int lineCount;

  /// Dorado bronce de las líneas.
  final Color lineColor;

  /// Brillo del pulso.
  final Color highlightColor;

  /// Color base (líneas menos iluminadas).
  final Color baseColor;

  @override
  State<CurvedLinesLoader> createState() => _CurvedLinesLoaderState();
}

class _CurvedLinesLoaderState extends State<CurvedLinesLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: _CurvedLinesPainter(
              progress: _controller.value,
              lineCount: widget.lineCount,
              lineColor: widget.lineColor,
              highlightColor: widget.highlightColor,
              baseColor: widget.baseColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _CurvedLinesPainter extends CustomPainter {
  _CurvedLinesPainter({
    required this.progress,
    required this.lineCount,
    required this.lineColor,
    required this.highlightColor,
    required this.baseColor,
  });

  final double progress;
  final int lineCount;
  final Color lineColor;
  final Color highlightColor;
  final Color baseColor;

  /// Curva continua en "S" dentro del tamaño indicado.
  Path _curvaS(Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path()..moveTo(w * 0.76, h * 0.12);
    // Giro superior hacia la izquierda.
    path.cubicTo(
      w * 0.30,
      h * 0.02,
      w * 0.22,
      h * 0.48,
      w * 0.50,
      h * 0.50,
    );
    // Giro inferior hacia la derecha.
    path.cubicTo(
      w * 0.78,
      h * 0.52,
      w * 0.70,
      h * 0.98,
      w * 0.24,
      h * 0.88,
    );
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    final separacion = size.height * 0.055;
    final centro = (lineCount - 1) / 2;

    for (var i = 0; i < lineCount; i++) {
      // Ondulación de 1-2 px, desfasada por línea.
      final onda = math.sin(progress * 2 * math.pi + i * 0.55) * 1.6;
      final desplazamiento = (i - centro) * separacion + onda;

      // Pulso luminoso que recorre las líneas de extremo a extremo.
      final fase = (progress - i * 0.08) % 1.0;
      final pulso = 0.5 + 0.5 * math.cos(fase * 2 * math.pi);
      final color = Color.lerp(baseColor, lineColor, pulso)!;
      paint.color = Color.lerp(color, highlightColor, pulso * pulso)!;

      canvas.save();
      canvas.translate(0, desplazamiento);
      canvas.drawPath(_curvaS(size), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_CurvedLinesPainter old) =>
      old.progress != progress ||
      old.lineCount != lineCount ||
      old.lineColor != lineColor;
}

/// Colores de la app para estados de carga (se mantiene coherente con el tema).
class AppLoaderColors {
  AppLoaderColors._();

  static const Color line = AppColors.cautiousBlue;
  static const Color highlight = AppColors.weatheredPebble;
  static const Color base = AppColors.jablon;
}
