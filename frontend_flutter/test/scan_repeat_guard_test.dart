import 'package:flutter_test/flutter_test.dart';
import 'package:sistema_tienda_cloud/utils/scan_repeat_guard.dart';

void main() {
  final base = DateTime(2026, 1, 1, 12);

  group('aceptarCodigoEscaneado', () {
    test('acepta de inmediato un código diferente al último escaneado', () {
      expect(
        aceptarCodigoEscaneado(
          codigo: '7501055300075',
          ultimoCodigo: '7501055300068',
          ultimaVezVisto: base,
          ahora: base.add(const Duration(milliseconds: 50)),
        ),
        isTrue,
      );
    });

    test('ignora el mismo código mientras sigue frente a la cámara', () {
      expect(
        aceptarCodigoEscaneado(
          codigo: '7501055300075',
          ultimoCodigo: '7501055300075',
          ultimaVezVisto: base,
          ahora: base.add(const Duration(milliseconds: 1199)),
        ),
        isFalse,
      );
    });

    test('acepta el mismo código al cumplirse la ventana de 1.2 s', () {
      expect(
        aceptarCodigoEscaneado(
          codigo: '7501055300075',
          ultimoCodigo: '7501055300075',
          ultimaVezVisto: base,
          ahora: base.add(kScanRepeatWindow),
        ),
        isTrue,
      );
    });

    test('acepta cuando no hay un código bloqueado', () {
      expect(
        aceptarCodigoEscaneado(
          codigo: '7501055300075',
          ultimoCodigo: null,
          ultimaVezVisto: null,
          ahora: base,
        ),
        isTrue,
      );
    });
  });

  group('debeOlvidarCodigoEscaneado', () {
    test('aún no olvida el código antes de 1 s sin verlo', () {
      expect(
        debeOlvidarCodigoEscaneado(
          ultimaVezVisto: base,
          ahora: base.add(const Duration(milliseconds: 999)),
        ),
        isFalse,
      );
    });

    test('olvida el código al cumplirse 1 s sin verlo', () {
      expect(
        debeOlvidarCodigoEscaneado(
          ultimaVezVisto: base,
          ahora: base.add(kScanAbsenceReset),
        ),
        isTrue,
      );
    });

    test('flujo: retirar el producto 1 s permite volver a sumar la unidad', () {
      var ultimoCodigo = '7501055300075';
      var ultimaVezVisto = base;
      const codigo = '7501055300075';

      // Primer frame: se agrega y queda bloqueado.
      expect(
        aceptarCodigoEscaneado(
          codigo: codigo,
          ultimoCodigo: ultimoCodigo,
          ultimaVezVisto: ultimaVezVisto,
          ahora: base,
        ),
        isFalse,
      );

      // Frames repetidos mientras sigue frente a la cámara: se ignoran.
      for (var ms = 300; ms <= 3000; ms += 300) {
        final ahora = base.add(Duration(milliseconds: ms));
        expect(
          aceptarCodigoEscaneado(
            codigo: codigo,
            ultimoCodigo: ultimoCodigo,
            ultimaVezVisto: ultimaVezVisto,
            ahora: ahora,
          ),
          isFalse,
        );
        ultimaVezVisto = ahora;
      }

      // La cámara deja de verlo; tras 1 s se olvida el código.
      final trasRetirar = ultimaVezVisto.add(kScanAbsenceReset);
      expect(
        debeOlvidarCodigoEscaneado(
          ultimaVezVisto: ultimaVezVisto,
          ahora: trasRetirar,
        ),
        isTrue,
      );

      // Al volver a apuntar se acepta como una nueva unidad.
      expect(
        aceptarCodigoEscaneado(
          codigo: codigo,
          ultimoCodigo: null,
          ultimaVezVisto: null,
          ahora: trasRetirar,
        ),
        isTrue,
      );
    });
  });
}
