import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/nota_proveedor.dart';
import '../services/api_service.dart';
import '../utils/nota_malife.dart';
import 'file_picker.dart';

/// Pide un `.malife.json`, lo valida y lo convierte en el preview de compra.
/// También permite seleccionar un PDF que se enviará a /invoices/parse-pdf.
Future<NotaProveedorParse?> importarNotaMalife(
  BuildContext context,
  ApiService api, {
  bool permitirPdf = true,
}) async {
  final contenido = await elegirArchivoTexto();
  if (contenido == null) return null;

  void avisar(String mensaje) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  // Detectamos si el contenido parece un JSON de MaLife.
  if (contenido.trim().startsWith('{') && contenido.trim().endsWith('}')) {
    final archivo = leerNotaMalife(contenido);
    try {
      return await api.parseInvoicePhoto(
        itemsJson: jsonEncode(archivo.items),
        supplier: archivo.supplier,
      );
    } on ApiException catch (error) {
      avisar(error.message);
      return null;
    } catch (_) {
      avisar('No se pudo importar la nota. Intenta de nuevo.');
      return null;
    }
  }

  // Si no es JSON, podría ser un PDF (texto extraído o vacío).
  // En el flujo actual, si no es JSON válido, avisamos.
  avisar('El archivo seleccionado no es un JSON de MaLife válido.');
  return null;
}

Future<NotaProveedorParse?> importarNotaPdf(
  BuildContext context,
  ApiService api,
  String filename,
  List<int> bytes,
) async {
  try {
    final nota = await api.parseInvoicePdf(bytes: bytes, filename: filename);
    // Abrir el mismo preview que el JSON
    Navigator.of(context).pushNamed('/invoice-scanner',
        arguments: {'api': api, 'inicial': nota});
    return nota;
  } on ApiException catch (error) {
    if (!context.mounted) return null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.message)));
    return null;
  } catch (_) {
    if (!context.mounted) return null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('No se pudo procesar el PDF. Intenta de nuevo.')));
    return null;
  }
}
