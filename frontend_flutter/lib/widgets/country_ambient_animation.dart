import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../config/country_config.dart';
import '../theme/app_theme.dart';

/// Micro-animación de ambiente por país para el fondo del encabezado.
///
/// Usa solo Flutter nativo ([CustomPainter] + [AnimationController]) con trazos
/// finos y un bucle lento y continuo. El color es el acento del país activo y
/// la opacidad se mantiene entre `0.12` y `0.22` para no afectar la lectura.
///
/// No intercepta eventos: envuelve su contenido en [IgnorePointer].
class CountryAmbientAnimation extends StatefulWidget {
  const CountryAmbientAnimation({
    super.key,
    this.country,
    this.opacity = 0.18,
    this.activa = true,
  });

  /// Código ISO del país. Si es `null` usa el país configurado en la tienda.
  final String? country;

  /// Opacidad general del trazo (se limita al rango `0.12`–`0.22`).
  final double opacity;

  /// Si es `false` detiene el [AnimationController]: útil mientras se cobra o
  /// se recorren listas largas para no consumir CPU en teléfonos de 2 GB.
  final bool activa;

  @override
  State<CountryAmbientAnimation> createState() =>
      CountryAmbientAnimationState();
}

class CountryAmbientAnimationState extends State<CountryAmbientAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Ruta modal actual; cuando otra ventana (p. ej. el cobro) se abre encima,
  /// el bucle se detiene automáticamente.
  ModalRoute<dynamic>? _ruta;

  /// Expone si el bucle está corriendo (para pruebas y diagnóstico).
  bool get isAnimating => _controller.isAnimating;

  String get _countryCode =>
      CountryConfig.byCode(widget.country ?? AppSettings.country).code;

  Duration get _duration => switch (_countryCode) {
    'MX' => const Duration(seconds: 9),
    'GT' => const Duration(seconds: 8),
    'SV' => const Duration(seconds: 7),
    'HN' => const Duration(seconds: 8),
    'CR' => const Duration(seconds: 7),
    'PA' => const Duration(seconds: 9),
    'NI' => const Duration(seconds: 8),
    _ => const Duration(seconds: 8),
  };

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _duration);
    AppSettings.revision.addListener(_onSettingsChanged);
  }

  /// Si cambia el país en la tienda se actualiza el trazo y la duración.
  void _onSettingsChanged() {
    if (!mounted) return;
    final nuevaDuracion = _duration;
    if (_controller.duration != nuevaDuracion) {
      _controller.duration = nuevaDuracion;
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ruta = ModalRoute.of(context);
    if (!identical(ruta, _ruta)) {
      _ruta?.secondaryAnimation?.removeListener(_syncAnimation);
      _ruta = ruta;
      _ruta?.secondaryAnimation?.addListener(_syncAnimation);
    }
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant CountryAmbientAnimation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nuevaDuracion = _duration;
    if (_controller.duration != nuevaDuracion) {
      _controller.duration = nuevaDuracion;
    }
    _syncAnimation();
  }

  /// Inicia o pausa el bucle según movimiento reducido, [TickerMode],
  /// [activa] y si esta ruta sigue siendo la visible (sin cobro encima).
  void _syncAnimation() {
    final sinMovimiento =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final tickerActivo = TickerMode.valuesOf(context).enabled;
    final rutaVisible =
        _ruta == null ||
        (_ruta!.isCurrent && (_ruta!.secondaryAnimation?.value ?? 0.0) == 0.0);
    final debeAnimar =
        widget.activa && !sinMovimiento && tickerActivo && rutaVisible;
    if (debeAnimar) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _ruta?.secondaryAnimation?.removeListener(_syncAnimation);
    AppSettings.revision.removeListener(_onSettingsChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = CountryConfig.byCode(widget.country ?? AppSettings.country);
    final acento = config.accentColor ?? AppTheme.countryAccent;
    final opacidad = widget.opacity.clamp(0.12, 0.22).toDouble();

    return IgnorePointer(
      child: RepaintBoundary(
        child: Opacity(
          opacity: opacidad,
          child: SizedBox.expand(
            child: CustomPaint(
              painter: _CountryAmbientPainter(
                code: config.code,
                color: acento,
                animation: _controller,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Trazos minimalistas de cada país. Se repinta con el [AnimationController]
/// sin reconstruir widgets en cada fotograma.
class _CountryAmbientPainter extends CustomPainter {
  _CountryAmbientPainter({
    required this.code,
    required this.color,
    required this.animation,
  }) : super(repaint: animation);

  final String code;
  final Color color;
  final Animation<double> animation;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final phase = animation.value * math.pi * 2;
    final scale = (size.height / 70).clamp(0.8, 1.6).toDouble();

    switch (code) {
      case 'MX':
        _paintMexico(canvas, size, phase);
      case 'GT':
        _paintGuatemala(canvas, size, phase, scale);
      case 'SV':
        _paintElSalvador(canvas, size, phase);
      case 'HN':
        _paintHonduras(canvas, size, phase, scale);
      case 'CR':
        _paintCostaRica(canvas, size, phase, scale);
      case 'PA':
        _paintPanama(canvas, size, phase);
      case 'NI':
        _paintNicaragua(canvas, size, phase, scale);
      default:
        _paintMexico(canvas, size, phase);
    }
  }

  Paint _stroke(Color color, double alpha, double width) {
    return Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true
      ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0).toDouble())
      ..strokeWidth = width;
  }

  Paint _fill(Color color, double alpha) {
    return Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true
      ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0).toDouble());
  }

  Path _wave(
    Size size, {
    required double baseline,
    required double amplitude,
    required double cycles,
    required double phase,
    double startX = 0,
    double? endX,
    int steps = 36,
  }) {
    final path = Path();
    final right = endX ?? size.width;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = startX + (right - startX) * t;
      final y =
          baseline + math.sin(t * cycles * math.pi * 2 + phase) * amplitude;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    return path;
  }

  // MX: líneas suaves de relieve/montaña con un pulso sutil.
  void _paintMexico(Canvas canvas, Size size, double phase) {
    final w = size.width;
    final h = size.height;
    final pulso = 0.5 + 0.5 * math.sin(phase);
    final capas = <({double base, double amp, double freq, double phase})>[
      (base: h * 0.98, amp: h * 0.42, freq: 1.6, phase: 0.2),
      (base: h * 0.92, amp: h * 0.30, freq: 2.4, phase: 1.1),
      (base: h * 0.86, amp: h * 0.18, freq: 3.4, phase: 2.0),
    ];
    for (var capa = 0; capa < capas.length; capa++) {
      final datos = capas[capa];
      final path = Path();
      final desplazamiento = math.sin(phase + capa * 0.9) * h * 0.015;
      const pasos = 38;
      for (var i = 0; i <= pasos; i++) {
        final t = i / pasos;
        final x = t * w;
        final relief =
            0.55 * math.sin(t * math.pi * datos.freq + datos.phase) +
            0.45 * math.sin(t * math.pi * datos.freq * 1.9 + datos.phase * 0.7);
        final y =
            datos.base -
            datos.amp * (0.42 + 0.32 * (0.5 + 0.5 * relief)) +
            desplazamiento;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final alpha = (0.78 - capa * 0.22) * (0.78 + 0.22 * pulso);
      if (capa == 0) {
        final relleno = Path.from(path)
          ..lineTo(w, h)
          ..lineTo(0, h)
          ..close();
        canvas.drawPath(relleno, _fill(color, 0.10 + 0.04 * pulso));
      }
      canvas.drawPath(path, _stroke(color, alpha, 1.25 - capa * 0.15));
    }
  }

  // GT: silueta minimalista de quetzal planeando suavemente.
  void _paintGuatemala(Canvas canvas, Size size, double phase, double scale) {
    final w = size.width;
    final h = size.height;
    final aleteo = math.sin(phase * 2);
    final centroX = w * 0.58 + math.sin(phase) * 6 * scale;
    final centroY = h * 0.42 + math.sin(phase * 2) * 2.5 * scale;
    Offset p(double x, double y) =>
        Offset(centroX + x * scale, centroY + y * scale);
    final grosor = 1.35 * scale;
    final suave = _stroke(color, 0.85, grosor);
    final tenue = _stroke(color, 0.45, grosor * 0.85);

    // Cuerpo estilizado.
    final cuerpo = Path()
      ..moveTo(centroX + 15 * scale, centroY - 2.5 * scale)
      ..quadraticBezierTo(
        centroX + 4 * scale,
        centroY - 8 * scale,
        centroX - 12 * scale,
        centroY - 1 * scale,
      )
      ..quadraticBezierTo(
        centroX - 22 * scale,
        centroY + 4 * scale,
        centroX - 30 * scale,
        centroY + 7 * scale,
      );
    canvas.drawPath(cuerpo, suave);

    // Cabeza y cresta.
    canvas.drawCircle(p(17, -4), 2.4 * scale, _fill(color, 0.8));
    canvas.drawLine(p(17, -6), p(22, -9), suave);

    // Ala superior que se eleva y baja muy despacio.
    final alaSuperior = Path()
      ..moveTo(centroX + 2 * scale, centroY - 5 * scale)
      ..quadraticBezierTo(
        centroX - 10 * scale,
        centroY - (15 + 5 * aleteo) * scale,
        centroX - 32 * scale,
        centroY - (11 + 3 * aleteo) * scale,
      );
    canvas.drawPath(alaSuperior, suave);

    // Ala inferior, más tenue.
    final alaInferior = Path()
      ..moveTo(centroX + 0 * scale, centroY - 1 * scale)
      ..quadraticBezierTo(
        centroX - 12 * scale,
        centroY + (10 + 4 * aleteo) * scale,
        centroX - 30 * scale,
        centroY + (9 + 2 * aleteo) * scale,
      );
    canvas.drawPath(alaInferior, tenue);

    // Plumas largas de la cola ondulando.
    for (var i = 0; i < 2; i++) {
      final cola = Path()
        ..moveTo(centroX - 28 * scale, centroY + 6 * scale)
        ..quadraticBezierTo(
          centroX - (46 + i * 4) * scale,
          centroY + (10 + i * 4 + math.sin(phase + i) * 2) * scale,
          centroX - (66 + i * 5) * scale,
          centroY + (15 + i * 5 + math.cos(phase + i) * 3) * scale,
        );
      canvas.drawPath(cola, i == 0 ? suave : tenue);
    }
  }

  // SV: ola continua suave (curva sinusoidal).
  void _paintElSalvador(Canvas canvas, Size size, double phase) {
    final w = size.width;
    final h = size.height;
    final principal = _wave(
      size,
      baseline: h * 0.62,
      amplitude: h * 0.16,
      cycles: 2.2,
      phase: phase,
    );
    final secundaria = _wave(
      size,
      baseline: h * 0.82,
      amplitude: h * 0.10,
      cycles: 1.6,
      phase: phase + 1.1,
    );
    canvas.drawPath(principal, _stroke(color, 0.82, 1.4));
    canvas.drawPath(secundaria, _stroke(color, 0.42, 1.1));
    // Destello que acompaña la cresta.
    final destello = _wave(
      size,
      baseline: h * 0.36,
      amplitude: h * 0.07,
      cycles: 1.3,
      phase: phase + 2.0,
    );
    canvas.drawPath(destello, _stroke(color, 0.30, 1.0));
    // Punto de espuma tenue en movimiento.
    final x = w * (0.5 + 0.42 * math.sin(phase));
    final y = h * 0.62 + math.sin(phase * 2) * h * 0.03;
    canvas.drawCircle(Offset(x, y), 1.6, _fill(color, 0.65));
  }

  // HN: ondas de brisa y una hoja flotando suavemente.
  void _paintHonduras(Canvas canvas, Size size, double phase, double scale) {
    final w = size.width;
    final h = size.height;
    for (var i = 0; i < 3; i++) {
      final brisa = _wave(
        size,
        baseline: h * (0.30 + i * 0.14),
        amplitude: h * (0.055 - i * 0.01),
        cycles: 1.2 + i * 0.35,
        phase: phase + i * 1.05,
        startX: w * (0.04 + i * 0.05),
        endX: w * (0.96 - i * 0.04),
      );
      canvas.drawPath(brisa, _stroke(color, 0.68 - i * 0.17, 1.25 - i * 0.12));
    }

    // Hoja flotante mecida por la brisa.
    final hojaX = w * 0.56 + math.sin(phase) * w * 0.05;
    final hojaY = h * 0.54 + math.sin(phase * 2) * h * 0.08;
    final giro = math.sin(phase) * 0.45 - 0.25;
    canvas.save();
    canvas.translate(hojaX, hojaY);
    canvas.rotate(giro);
    final largo = 10 * scale;
    final ancho = 4.2 * scale;
    final hoja = Path()
      ..moveTo(-largo, 0)
      ..quadraticBezierTo(0, -ancho * 1.5, largo, 0)
      ..quadraticBezierTo(0, ancho * 1.5, -largo, 0)
      ..close();
    canvas.drawPath(hoja, _stroke(color, 0.82, 1.2));
    canvas.drawLine(
      Offset(-largo * 0.72, 0),
      Offset(largo * 0.72, 0),
      _stroke(color, 0.48, 0.9),
    );
    canvas.restore();
  }

  // CR: ola tropical minimalista con sol tenue.
  void _paintCostaRica(Canvas canvas, Size size, double phase, double scale) {
    final w = size.width;
    final h = size.height;
    final ola = _wave(
      size,
      baseline: h * 0.68,
      amplitude: h * 0.15,
      cycles: 1.8,
      phase: phase,
    );
    final olaDetras = _wave(
      size,
      baseline: h * 0.48,
      amplitude: h * 0.08,
      cycles: 2.4,
      phase: phase + 1.5,
    );
    canvas.drawPath(olaDetras, _stroke(color, 0.34, 1.0));
    canvas.drawPath(ola, _stroke(color, 0.82, 1.45));

    // Cresta/espiral minimalista sobre la ola principal.
    final crestaX = w * (0.30 + 0.06 * math.sin(phase));
    final crestaY = h * 0.68 + math.sin(phase) * h * 0.03;
    final radio = 5.5 * scale;
    final cresta = Path()
      ..moveTo(crestaX - radio * 1.3, crestaY + radio * 0.5)
      ..quadraticBezierTo(
        crestaX,
        crestaY - radio * 1.8,
        crestaX + radio * 1.1,
        crestaY,
      )
      ..quadraticBezierTo(
        crestaX + radio * 0.4,
        crestaY + radio * 0.7,
        crestaX,
        crestaY + radio * 0.2,
      );
    canvas.drawPath(cresta, _stroke(color, 0.66, 1.1));

    // Sol tropical sugerido.
    final sol = Offset(w * 0.78, h * 0.30);
    final pulso = 0.5 + 0.5 * math.sin(phase);
    canvas.drawCircle(
      sol,
      (6 + 0.8 * pulso) * scale,
      _stroke(color, 0.38 + 0.12 * pulso, 1.0),
    );
  }

  // PA: dos ondas paralelas que se encuentran (dos océanos / canal).
  void _paintPanama(Canvas canvas, Size size, double phase) {
    final w = size.width;
    final h = size.height;
    final encuentro = w * 0.5;
    final amplitud = h * 0.13;
    final baseIzq = h * 0.54;
    final baseDer = h * 0.66;

    for (var i = 0; i < 2; i++) {
      final separacion = i * h * 0.09;
      final olaIzq = _wave(
        size,
        baseline: baseIzq - separacion,
        amplitude: amplitud * (1 - i * 0.25),
        cycles: 1.4,
        phase: phase + i * 0.6,
        startX: 0,
        endX: encuentro + w * 0.04,
      );
      final olaDer = _wave(
        size,
        baseline: baseDer - separacion,
        amplitude: amplitud * (1 - i * 0.25),
        cycles: 1.4,
        phase: -phase + i * 0.6 + 1.2,
        startX: encuentro - w * 0.04,
        endX: w,
      );
      canvas.drawPath(
        olaIzq,
        _stroke(color, i == 0 ? 0.82 : 0.46, i == 0 ? 1.4 : 1.05),
      );
      canvas.drawPath(
        olaDer,
        _stroke(color, i == 0 ? 0.72 : 0.40, i == 0 ? 1.35 : 1.0),
      );
    }

    // Pulso tenue donde se juntan ambos océanos.
    final pulso = 0.5 + 0.5 * math.sin(phase * 2);
    final centro = Offset(encuentro, h * 0.60);
    canvas.drawCircle(
      centro,
      (3.2 + 1.6 * pulso) * (h / 70).clamp(0.8, 1.4),
      _stroke(color, 0.45 + 0.25 * pulso, 1.0),
    );
  }

  // NI: silueta sutil de volcán con una onda de lago en la base.
  void _paintNicaragua(Canvas canvas, Size size, double phase, double scale) {
    final w = size.width;
    final h = size.height;
    final centroX = w * 0.54;
    final baseY = h * 0.78;
    final picoY = h * 0.16;
    final medioAncho = math.min(h * 0.82, w * 0.26);
    final crater = math.min(h * 0.13, medioAncho * 0.28);

    final volcan = Path()
      ..moveTo(centroX - medioAncho, baseY)
      ..quadraticBezierTo(
        centroX - medioAncho * 0.45,
        baseY - (baseY - picoY) * 0.58,
        centroX - crater,
        picoY,
      )
      ..lineTo(centroX + crater, picoY)
      ..quadraticBezierTo(
        centroX + medioAncho * 0.45,
        baseY - (baseY - picoY) * 0.58,
        centroX + medioAncho,
        baseY,
      );
    final relleno = Path.from(volcan)
      ..lineTo(centroX + medioAncho, baseY + 2)
      ..lineTo(centroX - medioAncho, baseY + 2)
      ..close();
    canvas.drawPath(relleno, _fill(color, 0.10));
    canvas.drawPath(volcan, _stroke(color, 0.78, 1.3));

    // Cráter y una leve fumarola.
    final humo = 0.5 + 0.5 * math.sin(phase);
    final fumarola = Path()
      ..moveTo(centroX, picoY - 2 * scale)
      ..quadraticBezierTo(
        centroX + (3 + humo * 2) * scale,
        picoY - 8 * scale,
        centroX - 2 * scale,
        picoY - 13 * scale,
      );
    canvas.drawPath(fumarola, _stroke(color, 0.36 + 0.14 * humo, 1.0));

    // Onda de lago en la base del volcán.
    final lago = _wave(
      size,
      baseline: baseY + h * 0.03,
      amplitude: h * 0.07,
      cycles: 2.0,
      phase: phase,
    );
    final lagoDetras = _wave(
      size,
      baseline: baseY + h * 0.11,
      amplitude: h * 0.055,
      cycles: 1.5,
      phase: phase + 1.3,
    );
    canvas.drawPath(lago, _stroke(color, 0.72, 1.35));
    canvas.drawPath(lagoDetras, _stroke(color, 0.38, 1.0));
  }

  @override
  bool shouldRepaint(covariant _CountryAmbientPainter oldDelegate) {
    return oldDelegate.code != code ||
        oldDelegate.color != color ||
        oldDelegate.animation != animation;
  }
}
