/// Edad legible ("1 año, 3 meses" / "4 meses" / "12 días").
String edadTexto(DateTime nacimiento, {DateTime? hasta}) {
  final fin = hasta ?? DateTime.now();
  if (fin.isBefore(nacimiento)) {
    return '';
  }
  var anios = fin.year - nacimiento.year;
  var meses = fin.month - nacimiento.month;
  if (fin.day < nacimiento.day) {
    meses -= 1;
  }
  if (meses < 0) {
    anios -= 1;
    meses += 12;
  }
  if (anios <= 0 && meses <= 0) {
    final dias = fin.difference(nacimiento).inDays;
    return dias <= 1 ? '1 día' : '$dias días';
  }
  final partes = <String>[];
  if (anios > 0) partes.add(anios == 1 ? '1 año' : '$anios años');
  if (meses > 0) partes.add(meses == 1 ? '1 mes' : '$meses meses');
  return partes.join(', ');
}
