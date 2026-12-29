import 'dart:convert';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Foto cuadrada desde el data URL base64 (o ícono si no hay).
class AnimalFoto extends StatelessWidget {
  const AnimalFoto({super.key, required this.foto, this.tamano = 64});

  final String? foto;
  final double tamano;

  @override
  Widget build(BuildContext context) {
    Widget contenido;
    final data = foto ?? '';
    // Limita la decodificación en RAM: nunca más de 2x el tamaño visible.
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
    final pixeles = (tamano * dpr).round();
    if (data.contains(',')) {
      try {
        contenido = Image.memory(
          base64Decode(data.split(',').last),
          width: tamano,
          height: tamano,
          cacheWidth: pixeles,
          cacheHeight: pixeles,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _icono(),
        );
      } catch (_) {
        contenido = _icono();
      }
    } else {
      contenido = _icono();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(width: tamano, height: tamano, child: contenido),
    );
  }

  Widget _icono() => Container(
    width: tamano,
    height: tamano,
    color: const Color(0xCC1F3B40),
    child: Icon(Icons.pets_rounded, color: AppTheme.sand, size: tamano * 0.46),
  );
}
