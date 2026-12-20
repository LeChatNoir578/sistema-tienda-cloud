import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Indicador de carga ligero con líneas curvas paralelas y pulsos suaves.
///
/// Usa un único [AnimationController] y se aísla con [RepaintBoundary] para
/// no repintar el resto de la pantalla (rendimiento en móviles de 4 GB).
class CurvedLinesLoader extends StatefulWidget {
  const CurvedLinesLoader({
    super.key,
    this.width = 140,
    this.height = 66,
    this.lineCount = 3,
  });

  final double width;
  final double height;
  final int lineCount;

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
      duration: const Duration(milliseconds: 1400),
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
            ),
          ),
        ),
      ),
    );
  }
}

class _CurvedLinesPainter extends CustomPainter {
  _CurvedLinesPainter({required this.progress, required this.lineCount});

  final double progress;
  final int lineCount;

  static const List<Color> _colores = <Color>[
    AppColors.cautiousBlue,
    AppColors.calmingSpace,
    AppColors.jablon,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < lineCount; i++) {
      final yBase = size.height * (0.30 + 0.20 * i);
      final amplitud = size.height * 0.10;
      final desfase = i * 0.9;
      final path = Path();
      for (double x = 0; x <= size.width; x += 3) {
        final t = x / size.width;
        final y =
            yBase +
            math.sin((t * 2 * math.pi) + progress * 2 * math.pi + desfase) *
                amplitud;
        if (x == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final pulso =
          0.45 + 0.55 * (0.5 + 0.5 * math.sin(progress * 2 * math.pi + i));
      paint.color = _colores[i % _colores.length].withValues(alpha: pulso);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_CurvedLinesPainter old) =>
      old.progress != progress || old.lineCount != lineCount;
}
