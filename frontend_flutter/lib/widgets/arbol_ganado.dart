import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/ganado.dart';
import '../theme/app_theme.dart';
import '../utils/edad.dart';
import 'animal_foto.dart';

const double _anchoNodo = 166;
const double _altoNodo = 152;
const double _separacionHorizontal = 58;
const double _separacionVertical = 14;
const double _padding = 16;

/// Árbol genealógico horizontal de descendencia (izquierda → derecha).
///
/// Las líneas tipo llave se dibujan con [CustomPainter] y todo el árbol vive
/// dentro de un [InteractiveViewer] para hacer zoom/pan en móvil.
class ArbolGanado extends StatelessWidget {
  const ArbolGanado({
    super.key,
    required this.raiz,
    required this.onAbrirFicha,
    required this.onAgregarCria,
    required this.onEditarSiguientePaso,
  });

  final ArbolAnimal raiz;
  final ValueChanged<ArbolAnimal> onAbrirFicha;
  final ValueChanged<ArbolAnimal> onAgregarCria;
  final ValueChanged<ArbolAnimal> onEditarSiguientePaso;

  @override
  Widget build(BuildContext context) {
    final layout = _LayoutArbol.calcular(raiz);
    final acento = AppTheme.acentoLivestock;

    return LayoutBuilder(
      builder: (context, constraints) {
        final anchoVisible = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : layout.size.width;
        final anchoHijo = math.max(layout.size.width, anchoVisible);
        final altoHijo = math.max(layout.size.height, 220.0);
        final altoVisible = altoHijo.clamp(220.0, 360.0);

        return Container(
          decoration: BoxDecoration(
            color: const Color(0x66101E21),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AppTheme.glassBorder.withValues(alpha: 0.65),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            height: altoVisible,
            width: double.infinity,
            child: InteractiveViewer(
              constrained: false,
              minScale: 0.45,
              maxScale: 2.6,
              boundaryMargin: const EdgeInsets.all(140),
              panEnabled: true,
              scaleEnabled: true,
              child: CustomPaint(
                painter: _ArbolGanadoPainter(
                  conexiones: layout.conexiones,
                  color: acento,
                ),
                child: SizedBox(
                  width: anchoHijo,
                  height: altoHijo,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final nodo in layout.nodos)
                        Positioned(
                          left: nodo.x,
                          top: nodo.y,
                          width: _anchoNodo,
                          height: _altoNodo,
                          child: _NodoArbol(
                            animal: nodo.animal,
                            esRaiz: nodo.esRaiz,
                            onAbrirFicha: () => onAbrirFicha(nodo.animal),
                            onAgregarCria: () => onAgregarCria(nodo.animal),
                            onEditarSiguientePaso: () =>
                                onEditarSiguientePaso(nodo.animal),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NodoPos {
  const _NodoPos({
    required this.animal,
    required this.profundidad,
    required this.x,
    required this.y,
    required this.esRaiz,
  });

  final ArbolAnimal animal;
  final int profundidad;
  final double x;
  final double y;
  final bool esRaiz;
}

class _Conexion {
  const _Conexion({
    required this.xOrigen,
    required this.yOrigen,
    required this.xMedio,
    required this.xDestino,
    required this.yDestino,
  });

  final double xOrigen;
  final double yOrigen;
  final double xMedio;
  final double xDestino;
  final double yDestino;
}

class _LayoutArbol {
  const _LayoutArbol({
    required this.nodos,
    required this.conexiones,
    required this.size,
  });

  final List<_NodoPos> nodos;
  final List<_Conexion> conexiones;
  final Size size;

  factory _LayoutArbol.calcular(ArbolAnimal raiz) {
    final nodos = <_NodoPos>[];
    final conexiones = <_Conexion>[];
    var cursorY = 0.0;
    var maxX = 0.0;
    var maxY = 0.0;

    double colocar(ArbolAnimal animal, int profundidad, {bool esRaiz = false}) {
      final x =
          _padding + profundidad * (_anchoNodo + _separacionHorizontal);
      final posHijos = <double>[];
      final xHijos = <double>[];
      for (final hijo in animal.hijos) {
        final yHijo = colocar(hijo, profundidad + 1);
        posHijos.add(yHijo);
        xHijos.add(
          _padding + (profundidad + 1) * (_anchoNodo + _separacionHorizontal),
        );
      }

      double y;
      if (posHijos.isEmpty) {
        y = _padding + cursorY;
        cursorY += _altoNodo + _separacionVertical;
      } else {
        y = (posHijos.first + posHijos.last) / 2;
      }

      nodos.add(
        _NodoPos(
          animal: animal,
          profundidad: profundidad,
          x: x,
          y: y,
          esRaiz: esRaiz,
        ),
      );
      maxX = math.max(maxX, x + _anchoNodo);
      maxY = math.max(maxY, y + _altoNodo);

      final xOrigen = x + _anchoNodo;
      final yOrigen = y + _altoNodo / 2;
      for (var i = 0; i < posHijos.length; i++) {
        final yHijo = posHijos[i];
        final xHijo = xHijos[i];
        conexiones.add(
          _Conexion(
            xOrigen: xOrigen,
            yOrigen: yOrigen,
            xMedio: xOrigen + _separacionHorizontal / 2,
            xDestino: xHijo,
            yDestino: yHijo + _altoNodo / 2,
          ),
        );
      }
      return y;
    }

    colocar(raiz, 0, esRaiz: true);
    return _LayoutArbol(
      nodos: nodos,
      conexiones: conexiones,
      size: Size(maxX + _padding, maxY + _padding),
    );
  }
}

class _NodoArbol extends StatelessWidget {
  const _NodoArbol({
    required this.animal,
    required this.esRaiz,
    required this.onAbrirFicha,
    required this.onAgregarCria,
    required this.onEditarSiguientePaso,
  });

  final ArbolAnimal animal;
  final bool esRaiz;
  final VoidCallback onAbrirFicha;
  final VoidCallback onAgregarCria;
  final VoidCallback onEditarSiguientePaso;

  @override
  Widget build(BuildContext context) {
    final acento = AppTheme.acentoLivestock;
    final edad = animal.nacimiento == null
        ? ''
        : edadTexto(animal.nacimiento!);
    final especieRaza = animal.raza.isEmpty
        ? animal.especie
        : '${animal.especie} · ${animal.raza}';
    final paso = animal.nextStep == null
        ? 'Agregar siguiente paso'
        : animal.textoSiguientePaso;
    final iconoSexo = animal.sexo == 'female'
        ? Icons.female_rounded
        : animal.sexo == 'male'
        ? Icons.male_rounded
        : Icons.help_outline_rounded;

    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xF2334B51), Color(0xF21F3B40)],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: esRaiz
                ? acento
                : AppTheme.glassBorder.withValues(alpha: 0.9),
            width: esRaiz ? 2 : 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onAbrirFicha,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    AnimalFoto(foto: animal.fotoBase64, tamano: 34),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  animal.nombreCorto,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.ivory,
                                  ),
                                ),
                              ),
                              if (esRaiz)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: acento.withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'RAÍZ',
                                    style: TextStyle(
                                      fontSize: 7.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                      color: AppTheme.ivory,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          Text(
                            especieRaza,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: AppTheme.mint,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Icon(iconoSexo, size: 12, color: AppTheme.sand),
                    const SizedBox(width: 2),
                    Text(
                      etiquetaSexoGanado(animal.sexo),
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.sand,
                      ),
                    ),
                    if (edad.isNotEmpty) ...[
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          '· $edad',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9.5,
                            color: AppTheme.mint,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onEditarSiguientePaso,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: acento.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: acento.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          animal.nextStep == null
                              ? Icons.add_task_rounded
                              : Icons.flag_outlined,
                          size: 11,
                          color: AppTheme.sand,
                        ),
                        const SizedBox(width: 3),
                        Expanded(
                          child: Text(
                            paso,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 9.3,
                              fontWeight: FontWeight.w700,
                              color: animal.nextStep == null
                                  ? AppTheme.mint
                                  : AppTheme.ivory,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _AccionNodo(
                      icon: Icons.badge_outlined,
                      tooltip: 'Abrir ficha de ${animal.nombreCorto}',
                      onTap: onAbrirFicha,
                    ),
                    const SizedBox(width: 4),
                    _AccionNodo(
                      icon: Icons.add_circle_outline_rounded,
                      tooltip: 'Agregar cría a ${animal.nombreCorto}',
                      onTap: onAgregarCria,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccionNodo extends StatelessWidget {
  const _AccionNodo({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 27,
          height: 24,
          decoration: BoxDecoration(
            color: const Color(0xCC1F3B40),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: AppTheme.glassBorder.withValues(alpha: 0.7),
            ),
          ),
          child: Icon(icon, size: 14, color: AppTheme.sand),
        ),
      ),
    );
  }
}

class _ArbolGanadoPainter extends CustomPainter {
  const _ArbolGanadoPainter({required this.conexiones, required this.color});

  final List<_Conexion> conexiones;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final linea = Paint()
      ..color = color.withValues(alpha: 0.62)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final punto = Paint()..color = color.withValues(alpha: 0.85);

    for (final conexion in conexiones) {
      _dibujarLlave(canvas, conexion, linea);
      canvas.drawCircle(
        Offset(conexion.xOrigen, conexion.yOrigen),
        2.1,
        punto,
      );
      canvas.drawCircle(
        Offset(conexion.xDestino, conexion.yDestino),
        2.1,
        punto,
      );
    }
  }

  void _dibujarLlave(Canvas canvas, _Conexion c, Paint paint) {
    final dy = c.yDestino - c.yOrigen;
    if (dy.abs() < 0.5) {
      canvas.drawLine(
        Offset(c.xOrigen, c.yOrigen),
        Offset(c.xDestino, c.yDestino),
        paint,
      );
      return;
    }
    const radio = 8.0;
    final direccion = dy > 0 ? 1.0 : -1.0;
    final path = Path()
      ..moveTo(c.xOrigen, c.yOrigen)
      ..lineTo(c.xMedio - radio, c.yOrigen)
      ..quadraticBezierTo(
        c.xMedio,
        c.yOrigen,
        c.xMedio,
        c.yOrigen + direccion * radio,
      )
      ..lineTo(c.xMedio, c.yDestino - direccion * radio)
      ..quadraticBezierTo(
        c.xMedio,
        c.yDestino,
        c.xMedio + radio,
        c.yDestino,
      )
      ..lineTo(c.xDestino, c.yDestino);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ArbolGanadoPainter oldDelegate) {
    return oldDelegate.conexiones != conexiones || oldDelegate.color != color;
  }
}
