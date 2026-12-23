import 'dart:convert';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/nota_proveedor.dart';
import 'formatters.dart';

/// Esquema del archivo MaLife que comparten el creador y el importador.
const String notaProveedorSchema = 'malife_supplier_note_v1';

/// Pie de página que llevan las notas exportadas en PDF.
const String notaProveedorPdfFooter =
    'Hecho con MaLife · Impórtalo a tu inventario en 1 toque';

double _redondear2(num valor) => (valor * 100).round() / 100;

String _dosDigitos(int valor) => valor.toString().padLeft(2, '0');

String _fechaCompacta(DateTime fecha) {
  final local = fecha.toLocal();
  return '${local.year}${_dosDigitos(local.month)}${_dosDigitos(local.day)}';
}

String _fechaCorta(DateTime fecha) {
  final local = fecha.toLocal();
  return '${local.year}-${_dosDigitos(local.month)}-${_dosDigitos(local.day)}';
}

/// `nota_proveedor_YYYYMMDD.malife.json` o `nota_proveedor_YYYYMMDD.pdf`.
String nombreArchivoNotaProveedor(DateTime fecha, {bool pdf = false}) {
  final base = 'nota_proveedor_${_fechaCompacta(fecha)}';
  return pdf ? '$base.pdf' : '$base.malife.json';
}

/// Construye la nota normalizada con subtotales y total ya calculados.
Map<String, dynamic> construirNotaProveedorJson({
  required List<NotaCreadorItem> items,
  String? supplier,
  String? customer,
  DateTime? generatedAt,
}) {
  final ahora = (generatedAt ?? DateTime.now()).toUtc();
  final proveedor = (supplier ?? '').trim();
  final cliente = (customer ?? '').trim();
  final renglones = items.where((item) => item.name.trim().isNotEmpty).map((
    item,
  ) {
    final subtotal = _redondear2(item.quantity * item.unitCost);
    return <String, dynamic>{
      'name': item.name.trim(),
      'quantity': item.quantity,
      'unit_cost': item.unitCost,
      'suggested_price': item.suggestedPrice,
      'subtotal': subtotal,
    };
  }).toList();
  final total = _redondear2(
    renglones.fold<double>(
      0,
      (suma, fila) => suma + (fila['subtotal'] as num).toDouble(),
    ),
  );

  return <String, dynamic>{
    'schema': notaProveedorSchema,
    'generated_at': ahora.toIso8601String(),
    'supplier': proveedor.isEmpty ? null : proveedor,
    'customer': cliente.isEmpty ? null : cliente,
    'items': renglones,
    'total': total,
  };
}

/// Serializa la nota con sangría legible para compartir por WhatsApp.
String codificarNotaProveedor(Map<String, dynamic> nota) =>
    const JsonEncoder.withIndent('  ').convert(nota);

/// Genera el PDF en memoria (tabla de productos, subtotales, total y pie).
Future<List<int>> generarPdfNotaProveedor(Map<String, dynamic> nota) async {
  final items = ((nota['items'] as List?) ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
  final fecha = DateTime.tryParse((nota['generated_at'] ?? '').toString());
  final proveedor = (nota['supplier'] ?? '').toString().trim();
  final cliente = (nota['customer'] ?? '').toString().trim();

  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.letter,
      margin: const pw.EdgeInsets.all(28),
      footer: (context) => pw.Column(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.Divider(color: PdfColors.grey400),
          pw.Text(
            notaProveedorPdfFooter,
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ],
      ),
      build: (context) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Nota de Proveedor',
              style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'MaLife',
              style: pw.TextStyle(
                fontSize: 22,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey400,
              ),
            ),
          ],
        ),
        pw.SizedBox(height: 4),
        pw.Text(
          fecha == null ? 'Fecha: -' : 'Fecha: ${_fechaCorta(fecha)}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
        if (proveedor.isNotEmpty)
          pw.Text(
            'Proveedor: $proveedor',
            style: const pw.TextStyle(fontSize: 10),
          ),
        if (cliente.isNotEmpty)
          pw.Text(
            'Cliente / tienda: $cliente',
            style: const pw.TextStyle(fontSize: 10),
          ),
        pw.SizedBox(height: 10),
        pw.TableHelper.fromTextArray(
          headers: const [
            'Producto',
            'Cant.',
            'Unitario',
            'Sugerido',
            'Subtotal',
          ],
          data: items
              .map(
                (i) => [
                  (i['name'] ?? '').toString(),
                  (i['quantity'] ?? 0).toString(),
                  formatMoney((i['unit_cost'] as num?) ?? 0),
                  i['suggested_price'] == null
                      ? '-'
                      : formatMoney((i['suggested_price'] as num?) ?? 0),
                  formatMoney((i['subtotal'] as num?) ?? 0),
                ],
              )
              .toList(),
          headerStyle: pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
          ),
          cellStyle: const pw.TextStyle(fontSize: 8.5),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.center,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
          },
        ),
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Total: ${formatMoney((nota['total'] as num?) ?? 0)}',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
        ),
      ],
    ),
  );
  return doc.save();
}
