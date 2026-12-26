import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/nota_proveedor.dart';
import '../services/api_service.dart';
import '../utils/nota_malife.dart';
import 'file_picker.dart';

bool _esPdf(List<int> bytes) {
  if (bytes.length < 4) return false;
  return bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46;
}

/// Pide una nota `.json` (o PDF) generada por MaLife, la valida y la
/// convierte en el preview editable de compra.
Future<NotaProveedorParse?> importarNotaMalife(
  BuildContext context,
  ApiService api, {
  bool permitirPdf = true,
}) async {
  final bytes = await elegirArchivoBytes(
    accept: '.json,.pdf,application/json,application/pdf',
  );
  if (bytes == null) return null;

  void avisar(String mensaje) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  // PDF generado por MaLife: extraemos su tabla (o avisamos que suba el .json).
  if (_esPdf(bytes)) {
    if (!permitirPdf) {
      avisar(
        'Para importar una nota en PDF usa "Importar PDF", o sube el '
        'archivo .json generado desde MaLife.',
      );
      return null;
    }
    try {
      final nota = await api.parseInvoicePdf(
        bytes: bytes,
        filename: 'Nota_MaLife.pdf',
      );
      if (nota.items.isEmpty) {
        avisar(
          'El PDF no contiene productos legibles de MaLife. '
          'Sube el archivo .json generado desde MaLife.',
        );
        return null;
      }
      return nota;
    } on ApiException catch (error) {
      avisar(
        'No se pudo leer el PDF como nota MaLife. '
        'Sube el archivo .json generado desde MaLife. ${error.message}',
      );
      return null;
    } catch (_) {
      avisar(
        'No se pudo leer el PDF. Sube el archivo .json generado desde MaLife.',
      );
      return null;
    }
  }

  final String contenido;
  try {
    contenido = utf8.decode(bytes).replaceFirst('\uFEFF', '');
  } on FormatException {
    avisar(
      'El archivo seleccionado no es un JSON de MaLife válido. '
      'Sube el archivo .json generado desde MaLife.',
    );
    return null;
  }

  final NotaMalifeArchivo archivo;
  try {
    archivo = leerNotaMalife(contenido);
  } on FormatException catch (error) {
    avisar(error.message);
    return null;
  }

  try {
    final nota = await api.parseInvoicePhoto(
      itemsJson: jsonEncode(archivo.items),
      supplier: archivo.supplier,
    );
    if (nota.items.isEmpty) {
      avisar('La nota no trae productos que se puedan importar.');
      return null;
    }
    return nota;
  } on ApiException catch (error) {
    avisar(error.message);
    return null;
  } catch (_) {
    avisar('No se pudo importar la nota. Intenta de nuevo.');
    return null;
  }
}

/// Sube un PDF de proveedor y devuelve la nota interpretada; el llamador
/// decide cuándo abrir el preview.
Future<NotaProveedorParse?> importarNotaPdf(
  BuildContext context,
  ApiService api,
  String filename,
  List<int> bytes,
) async {
  try {
    return await api.parseInvoicePdf(
      bytes: bytes,
      filename: filename.endsWith('.pdf') ? filename : 'nota.pdf',
    );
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
      ..showSnackBar(
        const SnackBar(
          content: Text('No se pudo procesar el PDF. Intenta de nuevo.'),
        ),
      );
    return null;
  }
}
