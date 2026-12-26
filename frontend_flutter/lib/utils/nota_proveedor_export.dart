import 'dart:convert';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/nota_proveedor.dart';
import 'categorias.dart';
import 'formatters.dart';

/// Esquema nativo unificado de la nota de proveedor (exportar e importar).
const String notaProveedorSchema = 'malife_nota_proveedor_v1';

/// Esquema anterior en inglés: se sigue leyendo por compatibilidad.
const String notaProveedorLegacySchema = 'malife_supplier_note_v1';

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

/// Limpia el nombre para el nombre de archivo: conserva letras (incluidos
/// acentos y ñ), números, guiones y guiones bajos; elimina espacios y
/// caracteres especiales.
String _sanitizarNombreArchivo(String nombre) {
  return nombre.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\u00C0-\u00FF]'), '');
}

/// `Nota_<Proveedor sanitizado>_<YYYYMMDD>.pdf` o `.malife.json`.
String nombreArchivoNotaProveedor(
  DateTime fecha, {
  bool pdf = false,
  String? proveedor,
}) {
  var base = 'Nota';
  final nombre = (proveedor ?? '').trim();
  if (nombre.isNotEmpty) {
    base = 'Nota_${_sanitizarNombreArchivo(nombre)}';
  }
  final sufijo = '_${_fechaCompacta(fecha)}';
  return pdf ? '$base$sufijo.pdf' : '$base$sufijo.malife.json';
}

/// `cantidad` sin decimales si es entero.
String _cantidadTexto(num cantidad) {
  final valor = cantidad.toDouble();
  if (valor == valor.roundToDouble()) {
    return valor.round().toString();
  }
  return valor.toString();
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
  final renglones = items
      .where((item) => item.name.trim().isNotEmpty)
      .map((item) {
        final subtotal = _redondear2(item.quantity * item.unitCost);
        final codigo = (item.codigoBarras ?? '').trim();
        final categoria = (item.categoria ?? '').trim();
        return <String, dynamic>{
          'nombre': item.name.trim(),
          'cantidad': item.quantity,
          'precio_compra': item.unitCost,
          'precio_venta': item.suggestedPrice,
          'codigo_barras': codigo.isEmpty ? null : codigo,
          'categoria': categoria.isEmpty ? kCategoriaGeneral : categoria,
          'subtotal': subtotal,
        };
      })
      .toList();
  final total = _redondear2(
    renglones.fold<double>(
      0,
      (suma, fila) => suma + (fila['subtotal'] as num).toDouble(),
    ),
  );

  return <String, dynamic>{
    'schema': notaProveedorSchema,
    'proveedor': proveedor.isEmpty ? null : proveedor,
    'fecha': ahora.toIso8601String(),
    'cliente': cliente.isEmpty ? null : cliente,
    'productos': renglones,
    'total': total,
  };
}

/// Serializa la nota con sangría legible para compartir por WhatsApp.
String codificarNotaProveedor(Map<String, dynamic> nota) =>
    const JsonEncoder.withIndent('  ').convert(nota);

/// Genera el PDF en memoria: título "Nota de Pedido / Entrega", datos del
/// proveedor (nombre, fecha, folio y cliente/tienda), tabla con las columnas
/// Cantidad | Producto | Precio Unitario | Precio Sugerido | Subtotal,
/// total general en negritas y pie de página.
Future<List<int>> generarPdfNotaProveedor(Map<String, dynamic> nota) async {
  final items = ((nota['productos'] ?? nota['items']) as List? ?? const [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
  final fecha = DateTime.tryParse(
    (nota['fecha'] ?? nota['generated_at'] ?? '').toString(),
  );
  final ahora = fecha ?? DateTime.now();
  final proveedor = (nota['proveedor'] ?? nota['supplier'] ?? '')
      .toString()
      .trim();
  final cliente = (nota['cliente'] ?? nota['customer'] ?? '')
      .toString()
      .trim();
  final folio = 'NP-${_fechaCompacta(ahora)}-001';

  final renglones = <List<dynamic>>[
    for (final i in items)
      <dynamic>[
        _cantidadTexto(
          ((i['cantidad'] ?? i['quantity']) as num?)?.toDouble() ?? 0,
        ),
        (i['nombre'] ?? i['name'] ?? '').toString(),
        formatMoney(
          ((i['precio_compra'] ?? i['unit_cost']) as num?)?.toDouble() ?? 0,
        ),
        (i['precio_venta'] ?? i['suggested_price']) == null
            ? '-'
            : formatMoney(
                (((i['precio_venta'] ?? i['suggested_price']) as num?)
                        ?.toDouble()) ??
                    0,
              ),
        formatMoney((i['subtotal'] as num?)?.toDouble() ?? 0),
      ],
  ];
  final total = (nota['total'] as num?)?.toDouble() ?? 0;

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
        pw.Text(
          'Nota de Pedido / Entrega',
          style: const pw.TextStyle(
            fontSize: 20,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 4),
        if (proveedor.isNotEmpty)
          pw.Text(
            'Nombre del Proveedor: $proveedor',
            style: const pw.TextStyle(fontSize: 10),
          ),
        pw.Text(
          'Fecha: ${_fechaCorta(ahora)}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
        pw.Text(
          'Folio: $folio',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
        if (cliente.isNotEmpty)
          pw.Text(
            'Cliente / tienda: $cliente',
            style: const pw.TextStyle(fontSize: 10),
          ),
        pw.SizedBox(height: 10),
        pw.TableHelper.fromTextArray(
          headers: const [
            'Cantidad',
            'Producto',
            'Precio Unitario',
            'Precio Sugerido',
            'Subtotal',
          ],
          data: renglones,
          cellPadding: const pw.EdgeInsets.symmetric(
            horizontal: 6,
            vertical: 4,
          ),
          headerStyle: const pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
          ),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellAlignments: {
            0: pw.Alignment.center,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
          },
          headerAlignments: {
            0: pw.Alignment.center,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
          },
          border: pw.TableBorder.all(),
        ),
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Total general: ${formatMoney(total)}',
            style: const pw.TextStyle(
              fontSize: 14,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
  );
  return doc.save();
}
