import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../config/screen_theme.dart';
import '../models/proveedor.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../services/offline_queue.dart';
import '../services/offline_snapshot.dart';
import '../utils/formatters.dart';
import '../utils/navigation.dart';
import '../widgets/glass_button.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_feedback.dart';
import '../widgets/landscape_background.dart';

/// Agenda de proveedores con seguimiento de llegadas.
class ProveedoresScreen extends StatefulWidget {
  const ProveedoresScreen({super.key, this.api});

  final ApiService? api;

  static Route<void> route() => instantRoute<void>(const ProveedoresScreen());

  @override
  State<ProveedoresScreen> createState() => _ProveedoresScreenState();
}

class _ProveedoresScreenState extends State<ProveedoresScreen> {
  late final ApiService _api;
  final ScreenTheme _theme = ScreenTheme.reportsFallback;
  final Set<String> _ocupados = <String>{};

  List<Proveedor> _proveedores = <Proveedor>[];
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? ApiService();
    _cargar();
  }

  @override
  void dispose() {
    _api.dispose();
    super.dispose();
  }

  void _ordenar() {
    _proveedores.sort((a, b) => a.proximaVisita.compareTo(b.proximaVisita));
  }

  Future<void> _cargar() async {
    if (mounted) {
      setState(() {
        if (_proveedores.isEmpty) _cargando = true;
        _error = null;
      });
    }
    try {
      final lista = await _api.getProveedores();
      if (!mounted) return;
      unawaited(OfflineSnapshot.guardar(proveedores: lista));
      setState(() {
        _proveedores = lista;
        _ordenar();
        _cargando = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar la agenda de proveedores.';
        _cargando = false;
      });
    }
  }

  void _snack(String mensaje) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(mensaje)));
  }

  Future<void> _nuevo() async {
    final datos = await _ProveedorFormDialog.show(context);
    if (!mounted || datos == null) return;
    try {
      final creado = await _api.crearProveedor(
        nombre: datos.nombre,
        telefono: datos.telefono,
        notaProductos: datos.nota,
        proximaVisita: datos.fecha,
        recurrencia: datos.recurrencia,
        montoPorPagar: datos.monto,
        fechaProximoPago: datos.fechaProximoPago,
        notaDeuda: datos.notaDeuda,
      );
      if (!mounted) return;
      setState(() {
        _proveedores = [..._proveedores, creado];
        _ordenar();
      });
      _snack('${creado.nombre} agregado a la agenda.');
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _editar(Proveedor proveedor) async {
    final datos = await _ProveedorFormDialog.show(
      context,
      proveedor: proveedor,
    );
    if (!mounted || datos == null) return;
    try {
      final actualizado = await _api.actualizarProveedor(
        proveedor.id,
        montoPorPagar: datos.monto,
        fechaProximoPago: datos.fechaProximoPago,
        notaDeuda: datos.notaDeuda,
      );
      if (!mounted) return;
      setState(() {
        final i = _proveedores.indexWhere((p) => p.id == actualizado.id);
        if (i >= 0) _proveedores[i] = actualizado;
        _ordenar();
      });
      _snack('${actualizado.nombre} actualizado.');
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  Future<void> _abonar(Proveedor proveedor) async {
    try {
      final actualizado = await _api.abonarProveedor(proveedor.id);
      if (!mounted) return;
      setState(() {
        final i = _proveedores.indexWhere((p) => p.id == actualizado.id);
        if (i >= 0) _proveedores[i] = actualizado;
        _ordenar();
      });
      _snack('Abono registrado: ${actualizado.nombre}');
    } on ApiException {
      // Sin conexión: el abono queda en la cola local.
      unawaited(
        OfflineQueue.instance.enqueue('abono', <String, dynamic>{
          'id': proveedor.id,
        }),
      );
      _snack('Sin conexión: el abono se guardó en la cola.');
    }
  }

  Future<void> _llegada(Proveedor proveedor) async {
    if (_ocupados.contains(proveedor.id)) return;
    setState(() => _ocupados.add(proveedor.id));
    try {
      final actualizado = await _api.cambiarEstadoProveedor(
        proveedor.id,
        estado: 'arrived',
      );
      if (!mounted) return;
      setState(() {
        final i = _proveedores.indexWhere((p) => p.id == actualizado.id);
        if (i >= 0) _proveedores[i] = actualizado;
        _ordenar();
      });
      _snack(
        actualizado.recurrente
            ? 'Llegada registrada. Próxima visita: '
                  '${_fechaCorta(actualizado.proximaVisita)}.'
            : 'Llegada de ${actualizado.nombre} registrada.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) setState(() => _ocupados.remove(proveedor.id));
    }
  }

  Future<void> _noLlegada(Proveedor proveedor) async {
    if (_ocupados.contains(proveedor.id)) return;
    final datos = await _ReprogramarDialog.show(context, proveedor: proveedor);
    if (!mounted || datos == null) return;
    setState(() => _ocupados.add(proveedor.id));
    try {
      final actualizado = await _api.cambiarEstadoProveedor(
        proveedor.id,
        estado: 'missed',
        proximaVisita: datos.fecha,
        nota: datos.nota,
      );
      if (!mounted) return;
      setState(() {
        final i = _proveedores.indexWhere((p) => p.id == actualizado.id);
        if (i >= 0) _proveedores[i] = actualizado;
        _ordenar();
      });
      _snack(
        '${actualizado.nombre}: falta registrada y reprogramada para '
        '${_fechaCorta(actualizado.proximaVisita)}.',
      );
    } on ApiException catch (error) {
      _snack(error.message);
    } finally {
      if (mounted) setState(() => _ocupados.remove(proveedor.id));
    }
  }

  Future<void> _eliminar(Proveedor proveedor) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.glassSurface,
        title: const Text('¿Eliminar proveedor?'),
        content: Text(
          'Se borrará ${proveedor.nombre} de la agenda. '
          'Los productos no se tocan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text(
              'Sí, borrar',
              style: TextStyle(color: AppTheme.terracottaLight),
            ),
          ),
        ],
      ),
    );
    if (confirmar != true) return;
    try {
      final mensaje = await _api.eliminarProveedor(proveedor.id);
      if (!mounted) return;
      setState(
        () => _proveedores = _proveedores
            .where((p) => p.id != proveedor.id)
            .toList(),
      );
      _snack(mensaje);
    } on ApiException catch (error) {
      _snack(error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GlassThemeScope(
      theme: _theme,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: LandscapeBackground(
          safeArea: true,
          assetPath: _theme.assetPath,
          scrimOverlay: _theme.scrimOverlay,
          fallbackGradient: _theme.fallbackGradient,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(),
                const SizedBox(height: 12),
                GlassButton(
                  label: '+ Nuevo proveedor',
                  icon: Icons.local_shipping_outlined,
                  filled: true,
                  tint: AppTheme.accentActual,
                  foreground: AppTheme.onAccentActual,
                  fontSize: 15,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  onPressed: _nuevo,
                ),
                const SizedBox(height: 12),
                Expanded(child: _buildLista()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      borderRadius: 20,
      blur: 0,
      child: Row(
        children: [
          GlassIcon(
            icon: Icons.local_shipping_outlined,
            size: 44,
            iconSize: 22,
            color: AppTheme.sand,
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Proveedores',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppTheme.ivory,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Agenda de llegadas y seguimiento',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: AppTheme.mint),
                ),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Actualizar',
            onPressed: _cargando ? null : _cargar,
          ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Volver',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }

  Widget _buildLista() {
    if (_cargando) {
      return const GlassLoading(message: 'Cargando proveedores...');
    }
    if (_error != null && _proveedores.isEmpty) {
      return GlassEmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'No se pudo conectar',
        message: _error!,
        action: SizedBox(
          width: 180,
          child: GlassButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            onPressed: _cargar,
          ),
        ),
      );
    }
    if (_proveedores.isEmpty) {
      return const GlassEmptyState(
        icon: Icons.local_shipping_outlined,
        title: 'Sin proveedores',
        message:
            'Agrega a quién le compras y cuándo esperas su próxima visita.',
      );
    }
    return ListView.builder(
      key: const PageStorageKey<String>('proveedores_list'),
      addAutomaticKeepAlives: false,
      scrollCacheExtent: const ScrollCacheExtent.pixels(250),
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: _proveedores.length,
      itemBuilder: (context, index) {
        final proveedor = _proveedores[index];
        return Padding(
          key: ValueKey(proveedor.id),
          padding: const EdgeInsets.only(bottom: 10),
          child: _ProveedorCard(
            proveedor: proveedor,
            ocupado: _ocupados.contains(proveedor.id),
            onLlegada: () => _llegada(proveedor),
            onNoLlegada: () => _noLlegada(proveedor),
            onEditar: () => _editar(proveedor),
            onAbonar: () => _abonar(proveedor),
            onEliminar: () => _eliminar(proveedor),
          ),
        );
      },
    );
  }
}

String _fechaCorta(DateTime fecha) {
  final local = fecha.toLocal();
  String dos(int v) => v.toString().padLeft(2, '0');
  return '${dos(local.day)}/${dos(local.month)}/${local.year}';
}

DateTime _soloDia(DateTime fecha) =>
    DateTime(fecha.year, fecha.month, fecha.day);

class _ProveedorCard extends StatelessWidget {
  const _ProveedorCard({
    required this.proveedor,
    required this.ocupado,
    required this.onLlegada,
    required this.onNoLlegada,
    required this.onEliminar,
    this.onEditar,
    this.onAbonar,
  });

  final Proveedor proveedor;
  final bool ocupado;
  final VoidCallback onLlegada;
  final VoidCallback onNoLlegada;
  final VoidCallback onEliminar;
  final VoidCallback? onEditar;
  final VoidCallback? onAbonar;

  @override
  Widget build(BuildContext context) {
    final hoy = _soloDia(DateTime.now());
    final visita = _soloDia(proveedor.proximaVisita.toLocal());
    final esHoy = visita == hoy;
    final atrasado = visita.isBefore(hoy);
    final visitado =
        proveedor.ultimoEstado == 'arrived' && !proveedor.recurrente;
    final (badge, color, icono) = visitado
        ? ('Visitado', AppTheme.acentoLivestock, Icons.check_circle_outline)
        : esHoy
        ? ('Llega hoy', AppTheme.accentActual, Icons.today_rounded)
        : atrasado
        ? ('Atrasado / No llegó', AppTheme.danger, Icons.warning_amber_rounded)
        : (
            'Próximo: ${_fechaCorta(proveedor.proximaVisita)}',
            AppTheme.mint,
            Icons.event_rounded,
          );

    return GlassContainer(
      padding: const EdgeInsets.all(13),
      borderRadius: 16,
      blur: 0,
      showShadow: false,
      borderColor: atrasado
          ? AppTheme.danger.withValues(alpha: 0.55)
          : AppTheme.glassBorder,
      gradient: const LinearGradient(
        colors: [Color(0xCC334B51), Color(0xB31F3B40)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      proveedor.nombre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.ivory,
                      ),
                    ),
                    if ((proveedor.telefono ?? '').isNotEmpty)
                      Text(
                        proveedor.telefono!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.mint,
                        ),
                      ),
                    if ((proveedor.notaProductos ?? '').isNotEmpty)
                      Text(
                        proveedor.notaProductos!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.mint,
                        ),
                      ),
                  ],
                ),
              ),
              if (onEditar != null)
                GlassIconButton(
                  icon: Icons.edit_outlined,
                  size: 34,
                  iconSize: 17,
                  color: AppTheme.sand,
                  tooltip: 'Editar proveedor',
                  onPressed: () => onEditar!(),
                ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: Icons.delete_outline_rounded,
                size: 34,
                iconSize: 17,
                color: AppTheme.roseMuted,
                tooltip: 'Eliminar proveedor',
                onPressed: ocupado ? null : onEliminar,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              GlassChip(
                label: badge,
                icon: icono,
                color: color,
                textColor: AppTheme.ivory,
                fontSize: 10,
              ),
              GlassChip(
                label: proveedor.etiquetaRecurrencia,
                icon: Icons.repeat_rounded,
                color: AppTheme.mint,
                textColor: AppTheme.ivory,
                fontSize: 10,
              ),
              if (proveedor.faltas > 0)
                GlassChip(
                  label:
                      '${proveedor.faltas} ${proveedor.faltas == 1 ? 'falta' : 'faltas'}',
                  icon: Icons.event_busy_rounded,
                  color: AppTheme.danger,
                  textColor: AppTheme.ivory,
                  fontSize: 10,
                ),
            ],
          ),
          if ((proveedor.ultimaNota ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              proveedor.ultimaNota!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppTheme.mint),
            ),
          ],
          if (proveedor.montoPorPagar > 0) ...[
            const SizedBox(height: 8),
            Text(
              'Saldo pendiente: ${formatMoney(proveedor.montoPorPagar)}',
              style: const TextStyle(fontSize: 11.5, color: AppTheme.amber),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: 'Llegó',
                  icon: Icons.check_rounded,
                  filled: true,
                  tint: AppTheme.accentActual,
                  foreground: AppTheme.onAccentActual,
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: ocupado ? null : onLlegada,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GlassButton(
                  label: 'No llegó',
                  icon: Icons.close_rounded,
                  tint: AppTheme.danger,
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: ocupado ? null : onNoLlegada,
                ),
              ),
              if (onAbonar != null && proveedor.montoPorPagar > 0) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: GlassButton(
                    label: 'Abonar / Marcar pagado',
                    icon: Icons.payments_outlined,
                    filled: true,
                    tint: AppTheme.accentActual,
                    foreground: AppTheme.onAccentActual,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    onPressed: onAbonar,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Formulario corto de un proveedor nuevo o editado.
class _ProveedorFormDialog extends StatefulWidget {
  const _ProveedorFormDialog({this.proveedor});

  final Proveedor? proveedor;

  static Future<
    ({
      String nombre,
      String? telefono,
      String? nota,
      DateTime fecha,
      String recurrencia,
      double monto,
      String? notaDeuda,
      DateTime? fechaProximoPago,
    })?
  >
  show(BuildContext context, {Proveedor? proveedor}) {
    return showDialog<
      ({
        String nombre,
        String? telefono,
        String? nota,
        DateTime fecha,
        String recurrencia,
        double monto,
        String? notaDeuda,
        DateTime? fechaProximoPago,
      })
    >(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _ProveedorFormDialog(proveedor: proveedor),
    );
  }

  @override
  State<_ProveedorFormDialog> createState() => _ProveedorFormDialogState();
}

class _ProveedorFormDialogState extends State<_ProveedorFormDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nombre = TextEditingController();
  final _telefono = TextEditingController();
  final _nota = TextEditingController();
  final _monto = TextEditingController();
  final _notaDeuda = TextEditingController();
  DateTime _fecha = DateTime.now().add(const Duration(days: 1));
  String _recurrencia = 'once';
  DateTime? _fechaProximoPago;

  @override
  void initState() {
    super.initState();
    final proveedor = widget.proveedor;
    if (proveedor != null) {
      _nombre.text = proveedor.nombre;
      _telefono.text = proveedor.telefono ?? '';
      _nota.text = proveedor.notaProductos ?? '';
      _monto.text = proveedor.montoPorPagar.toString();
      _notaDeuda.text = proveedor.notaDeuda ?? '';
      _fecha = proveedor.proximaVisita;
      _recurrencia = proveedor.recurrencia;
      _fechaProximoPago = proveedor.fechaProximoPago;
    }
  }

  @override
  void dispose() {
    _nombre.dispose();
    _telefono.dispose();
    _nota.dispose();
    _monto.dispose();
    _notaDeuda.dispose();
    super.dispose();
  }

  Future<void> _elegirFecha() async {
    final elegida = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (elegida != null && mounted) setState(() => _fecha = elegida);
  }

  Future<void> _elegirFechaProximoPago() async {
    final base = _fechaProximoPago ?? _fecha;
    final elegida = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (elegida != null && mounted) {
      setState(() => _fechaProximoPago = elegida);
    }
  }

  void _guardar() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop((
      nombre: _nombre.text.trim(),
      telefono: _telefono.text.trim().isEmpty ? null : _telefono.text.trim(),
      nota: _nota.text.trim().isEmpty ? null : _nota.text.trim(),
      fecha: _fecha,
      recurrencia: _recurrencia,
      monto: double.tryParse(_monto.text.trim()) ?? 0.0,
      notaDeuda: _notaDeuda.text.trim().isEmpty ? null : _notaDeuda.text.trim(),
      fechaProximoPago: _fechaProximoPago,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text(
        widget.proveedor == null ? 'Nuevo proveedor' : 'Editar proveedor',
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassTextField(
                  controller: _nombre,
                  hint: 'Nombre (ej. Coca-Cola)',
                  icon: Icons.storefront_outlined,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  validator: (valor) => (valor ?? '').trim().isEmpty
                      ? 'Escribe el nombre del proveedor.'
                      : null,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _telefono,
                  hint: 'Teléfono (opcional)',
                  icon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _nota,
                  hint: 'Qué surte (opcional, ej. Refrescos, agua)',
                  icon: Icons.notes_rounded,
                  textInputAction: TextInputAction.done,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _monto,
                  hint: '¿Cuánto se le debe? (0 si no debe)',
                  icon: Icons.money_outlined,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: 8),
                GlassTextField(
                  controller: _notaDeuda,
                  hint: 'Nota de la deuda (opcional)',
                  icon: Icons.receipt_long_outlined,
                  textInputAction: TextInputAction.done,
                ),
                const SizedBox(height: 8),
                GlassButton(
                  label: _fechaProximoPago == null
                      ? 'Sin fecha de pago'
                      : 'Fecha de pago: ${_fechaCorta(_fechaProximoPago!)}',
                  icon: Icons.event_rounded,
                  fontSize: 13,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  onPressed: _elegirFechaProximoPago,
                ),
                const SizedBox(height: 8),
                GlassButton(
                  label: 'Llegada esperada: ${_fechaCorta(_fecha)}',
                  icon: Icons.event_rounded,
                  fontSize: 13,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  onPressed: _elegirFecha,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final (valor, etiqueta) in const [
                      ('once', 'Una vez'),
                      ('weekly', 'Semanal'),
                      ('biweekly', 'Quincenal'),
                      ('monthly', 'Mensual'),
                    ])
                      _OpcionChip(
                        label: etiqueta,
                        selected: _recurrencia == valor,
                        onTap: () => setState(() => _recurrencia = valor),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        TextButton(onPressed: _guardar, child: const Text('Guardar')),
      ],
    );
  }
}

/// Registra la falta y permite reprogramar en un solo paso.
class _ReprogramarDialog extends StatefulWidget {
  const _ReprogramarDialog({required this.proveedor});

  final Proveedor proveedor;

  static Future<({DateTime fecha, String? nota})?> show(
    BuildContext context, {
    required Proveedor proveedor,
  }) {
    return showDialog<({DateTime fecha, String? nota})>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _ReprogramarDialog(proveedor: proveedor),
    );
  }

  @override
  State<_ReprogramarDialog> createState() => _ReprogramarDialogState();
}

class _ReprogramarDialogState extends State<_ReprogramarDialog> {
  final _nota = TextEditingController();
  late DateTime _fecha = widget.proveedor.proximaVisita.isBefore(DateTime.now())
      ? DateTime.now().add(const Duration(days: 1))
      : widget.proveedor.proximaVisita;

  @override
  void dispose() {
    _nota.dispose();
    super.dispose();
  }

  Future<void> _elegirFecha() async {
    final elegida = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (elegida != null && mounted) setState(() => _fecha = elegida);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.glassSurface,
      title: Text('No llegó · ${widget.proveedor.nombre}'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Se registrará la falta y podrás dejar la nueva fecha. '
              'El historial no se pierde.',
              style: TextStyle(fontSize: 12.5, color: AppTheme.mint),
            ),
            const SizedBox(height: 10),
            GlassButton(
              label: 'Reprogramar para: ${_fechaCorta(_fecha)}',
              icon: Icons.event_repeat_rounded,
              fontSize: 13,
              padding: const EdgeInsets.symmetric(vertical: 11),
              onPressed: _elegirFecha,
            ),
            const SizedBox(height: 8),
            GlassTextField(
              controller: _nota,
              hint: 'Nota (opcional, ej. avisó que viene mañana)',
              icon: Icons.notes_rounded,
              textInputAction: TextInputAction.done,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop((
            fecha: _fecha,
            nota: _nota.text.trim().isEmpty ? null : _nota.text.trim(),
          )),
          child: const Text('Registrar y reprogramar'),
        ),
      ],
    );
  }
}

class _OpcionChip extends StatelessWidget {
  const _OpcionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.accentActual
                : AppTheme.glassSurface.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppTheme.accentActual : AppTheme.glassBorder,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? AppTheme.onAccentActual : AppTheme.ivory,
            ),
          ),
        ),
      ),
    );
  }
}
