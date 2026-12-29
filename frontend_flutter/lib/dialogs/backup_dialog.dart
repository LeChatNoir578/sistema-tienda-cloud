import 'dart:convert';

import 'package:flutter/material.dart';

import '../config/app_settings.dart';
import '../config/screen_theme.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/download_file.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/responsive_layout.dart';

/// Sección "Respaldo de Datos": exporta JSON/CSV y guarda copias en la nube.
///
/// Los datos no se piden al backend hasta que el usuario pulsa cada botón.
class BackupDialog extends StatefulWidget {
  const BackupDialog({super.key, required this.api, this.onDescargar});

  final ApiService api;

  /// Inyectable en pruebas; por defecto descarga en el navegador.
  final void Function(String nombre, String contenido, String mime)?
  onDescargar;

  static Future<void> show(
    BuildContext context, {
    required ApiService api,
    ScreenTheme? theme,
    void Function(String nombre, String contenido, String mime)? onDescargar,
  }) {
    final resolved =
        theme ??
        GlassThemeScope.maybeOf(context) ??
        ScreenTheme.dashboardFallback;
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.66),
      builder: (_) => GlassThemeScope(
        theme: resolved,
        child: BackupDialog(api: api, onDescargar: onDescargar),
      ),
    );
  }

  @override
  State<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<BackupDialog> {
  String? _accion; // clave de la acción en curso
  String? _error;
  String? _ultimoRespaldo;

  @override
  void initState() {
    super.initState();
    _cargarUltimoRespaldo();
  }

  void _descargar(String nombre, String contenido, String mime) {
    final callback = widget.onDescargar ?? descargarArchivo;
    callback(nombre, contenido, mime);
  }

  String _fechaArchivo() {
    final ahora = DateTime.now();
    String dos(int v) => v.toString().padLeft(2, '0');
    return '${ahora.year}-${dos(ahora.month)}-${dos(ahora.day)}';
  }

  String _fechaBonita(String iso) {
    if (iso.length >= 16) {
      return '${iso.substring(0, 10)} ${iso.substring(11, 16)}';
    }
    return iso;
  }

  /// Sólo metadatos: no se cargan los datos del respaldo.
  Future<void> _cargarUltimoRespaldo() async {
    try {
      final snapshots = await widget.api.getSnapshots();
      if (!mounted) {
        return;
      }
      if (snapshots.isNotEmpty) {
        final iso = (snapshots.first['exported_at'] ?? '').toString();
        setState(() => _ultimoRespaldo = iso.isEmpty ? null : iso);
      }
    } catch (_) {
      // Sin conexión simplemente no se muestra la fecha.
    }
  }

  Future<void> _ejecutar(String accion, Future<void> Function() tarea) async {
    if (_accion != null) {
      return;
    }
    setState(() {
      _accion = accion;
      _error = null;
    });
    try {
      await tarea();
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo completar la operación.');
      }
    } finally {
      if (mounted) {
        setState(() => _accion = null);
      }
    }
  }

  Future<void> _descargarJson() {
    return _ejecutar('json', () async {
      final data = await widget.api.exportarRespaldoJson();
      _descargar(
        'respaldo_tienda_${_fechaArchivo()}.json',
        const JsonEncoder.withIndent('  ').convert(data),
        'application/json',
      );
    });
  }

  Future<void> _descargarCsv(String coleccion, String prefijo) {
    return _ejecutar(coleccion, () async {
      final contenido = await widget.api.exportarCsv(coleccion);
      _descargar('${prefijo}_${_fechaArchivo()}.csv', contenido, 'text/csv');
    });
  }

  Future<void> _guardarSnapshot() {
    return _ejecutar('snapshot', () async {
      final meta = await widget.api.guardarSnapshot();
      if (!mounted) {
        return;
      }
      final iso = (meta['exported_at'] ?? meta['fecha'] ?? '').toString();
      setState(() => _ultimoRespaldo = iso.isEmpty ? null : iso);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ResponsiveCenter(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: Responsive.anchoFormulario(
              MediaQuery.sizeOf(context).width,
              maxWidthMovil: 520,
            ),
            maxHeight: MediaQuery.sizeOf(context).height * 0.94,
          ),
          child: SingleChildScrollView(
            child: GlassContainer(
              padding: const EdgeInsets.all(24),
              borderRadius: 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      GlassIcon(
                        icon: Icons.backup_outlined,
                        size: 52,
                        iconSize: 26,
                        color: AppTheme.sand,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppSettings.t('respaldo_titulo'),
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: AppTheme.ivory,
                              ),
                            ),
                            SizedBox(height: 3),
                            Text(
                              AppSettings.t('respaldo_subtitulo'),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.mint,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GlassIconButton(
                        icon: Icons.close_rounded,
                        tooltip: AppSettings.t('cerrar'),
                        onPressed: _accion != null
                            ? null
                            : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 16),
                  if (_error != null) ...[
                    GlassErrorBox(message: _error!),
                    const SizedBox(height: 14),
                  ],
                  GlassButton(
                    label: AppSettings.t('descargar_respaldo'),
                    icon: Icons.download_rounded,
                    primary: true,
                    fontSize: 15,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    loading: _accion == 'json',
                    onPressed: _accion == null ? _descargarJson : null,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppSettings.t('excel_csv'),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _BotonLigero(
                    label: AppSettings.t('exportar_inventario'),
                    icon: Icons.inventory_2_outlined,
                    loading: _accion == 'products',
                    onPressed: _accion == null
                        ? () => _descargarCsv('products', 'inventario')
                        : null,
                  ),
                  const SizedBox(height: 8),
                  _BotonLigero(
                    label: AppSettings.t('exportar_ventas'),
                    icon: Icons.receipt_long_outlined,
                    loading: _accion == 'invoices',
                    onPressed: _accion == null
                        ? () => _descargarCsv('invoices', 'ventas')
                        : null,
                  ),
                  const SizedBox(height: 8),
                  _BotonLigero(
                    label: AppSettings.t('exportar_fiado'),
                    icon: Icons.account_balance_wallet_outlined,
                    loading: _accion == 'debtors',
                    onPressed: _accion == null
                        ? () => _descargarCsv('debtors', 'fiado_deudores')
                        : null,
                  ),
                  const SizedBox(height: 16),
                  Divider(color: AppTheme.glassBorder, height: 1),
                  const SizedBox(height: 12),
                  GlassButton(
                    label: AppSettings.t('guardar_nube'),
                    icon: Icons.cloud_upload_outlined,
                    fontSize: 14.5,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    loading: _accion == 'snapshot',
                    onPressed: _accion == null ? _guardarSnapshot : null,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _ultimoRespaldo == null
                        ? 'Sin respaldos guardados en la nube.'
                        : 'Último respaldo guardado: '
                              '${_fechaBonita(_ultimoRespaldo!)}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.mint.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Botón secundario ligero para las exportaciones CSV.
class _BotonLigero extends StatelessWidget {
  const _BotonLigero({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null && !loading ? 0.55 : 1,
      child: GlassContainer(
        onTap: onPressed,
        borderRadius: 12,
        blur: 0,
        showShadow: false,
        borderColor: AppTheme.glassBorder,
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xCC334B51), Color(0xB31F3B40)],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            if (loading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 20, color: AppTheme.sand),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.sandLight,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Icon(Icons.download_rounded, size: 18, color: AppTheme.sand),
          ],
        ),
      ),
    );
  }
}
