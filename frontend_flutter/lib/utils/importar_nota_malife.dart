import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/nota_proveedor.dart';
import '../services/api_service.dart';
import 'file_picker.dart';
import 'nota_malife.dart';

/// Pide un `.malife.json`, lo valida y lo convierte en el preview de compra.
Future<NotaProveedorParse?> importarNotaMalife(
  BuildContext context,
  ApiService api,
) async {
  final contenido = await elegirArchivoTexto();
  if (contenido == null) return null;

  void avisar(String mensaje) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  final NotaMalifeArchivo archivo;
  try {
    archivo = leerNotaMalife(contenido);
  } on FormatException catch (error) {
    avisar(error.message);
    return null;
  }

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
