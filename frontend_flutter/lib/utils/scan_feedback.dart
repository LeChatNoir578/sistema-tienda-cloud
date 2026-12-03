import 'dart:async';

import 'package:flutter/services.dart';

import 'scan_beep_stub.dart' if (dart.library.html) 'scan_beep_web.dart';

/// Feedback sensorial al leer un código válido:
/// vibración `mediumImpact` + bip corto de caja registradora (Web Audio API).
void scanFeedback() {
  unawaited(HapticFeedback.mediumImpact());
  playScanBeep();
}
