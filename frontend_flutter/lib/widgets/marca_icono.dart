import 'package:flutter/material.dart';

/// Ícono de marca MaLife dibujado con [CustomPaint] (cero imágenes).
///
/// Figura geométrica blanca de bordes redondeados con dos líneas
/// horizontales paralelas a su lado. En idiomas RTL (urdu) las líneas se
/// dibujan al lado derecho.
class MarcaIcono extends StatelessWidget {
  const MarcaIcono({
    super.key,
    this.size = 48,
    this.color = const Color(0xFFF5F3EE),
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _MarcaPainter(color: color, rtl: rtl),
      ),
    );
  }
}

class _MarcaPainter extends CustomPainter {
  _MarcaPainter({required this.color, required this.rtl});

  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..color = color;

    canvas.save();
    if (rtl) {
      // Espeja el diseño para urdu sin cambiar su proporción.
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }

    // Figura principal: rectángulo redondeado a la derecha.
    final cuerpo = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.34, h * 0.16, w * 0.58, h * 0.68),
      Radius.circular(h * 0.18),
    );
    canvas.drawRRect(cuerpo, paint);

    // Dos líneas horizontales paralelas a la izquierda.
    final linea = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = h * 0.085;
    canvas.drawLine(
      Offset(w * 0.08, h * 0.38),
      Offset(w * 0.24, h * 0.38),
      linea,
    );
    canvas.drawLine(
      Offset(w * 0.08, h * 0.54),
      Offset(w * 0.24, h * 0.54),
      linea,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarcaPainter old) => old.color != color || old.rtl != rtl;
}
