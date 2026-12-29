import '../theme/app_colors.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/screen_theme.dart';
import '../theme/app_theme.dart';

/// Contenedor Crystal Glass optimizado para equipos de 2 GB de RAM.
///
/// El efecto se logra con un fondo oscuro translúcido sólido y un borde sutil
/// de 1 px, sin [BackdropFilter] ni `ImageFilter.blur` (cada pase de desenfoque
/// cuesta un render target completo en GPU y satura la memoria en móviles).
/// Los parámetros `blur`/`blurSigmaY` se conservan por compatibilidad con los
/// temas existentes, pero ya no crean filtros de desenfoque.
/// Lee la calibración del [GlassThemeScope] activo; los parámetros explícitos
/// tienen prioridad para casos especiales.
class GlassContainer extends StatelessWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.borderRadius = 18,
    this.blur,
    this.blurSigmaY,
    this.onTap,
    this.gradient,
    this.borderColor,
    this.borderWidth,
    this.width,
    this.height,
    this.showShadow = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double? blur;
  final double? blurSigmaY;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final Color? borderColor;
  final double? borderWidth;
  final double? width;
  final double? height;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final theme = GlassThemeScope.of(context);
    // Sin BackdropFilter: fondo translúcido oscuro (~0.88) + borde de 1 px.
    final effectiveBorderColor = borderColor ?? theme.borderColor;
    final effectiveBorderWidth = borderWidth ?? 1.0;
    final inicio = theme.glassOpacityStart.clamp(0.82, 0.94);
    final fin = theme.glassOpacityEnd.clamp(0.80, 0.92);
    final effectiveGradient =
        gradient ??
        LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            theme.glassTintColor.withValues(alpha: inicio),
            theme.glassTintColor.withValues(alpha: fin),
          ],
        );
    final radius = BorderRadius.circular(borderRadius);

    Widget glass = Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: effectiveGradient,
        border: Border.all(
          color: effectiveBorderColor,
          width: effectiveBorderWidth,
        ),
      ),
      child: child,
    );

    if (onTap != null) {
      glass = Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          splashColor: AppTheme.accent.withValues(alpha: 0.10),
          highlightColor: AppColors.cautiousBlue.withValues(alpha: 0.05),
          child: glass,
        ),
      );
    }

    if (showShadow) {
      glass = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.10),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: glass,
      );
    }

    return glass;
  }
}

/// Ícono encerrado en su propio bloque Crystal Glass.
class GlassIcon extends StatelessWidget {
  const GlassIcon({
    super.key,
    required this.icon,
    this.size = 44,
    this.iconSize,
    this.color,
    this.blur,
    this.blurSigmaY,
  });

  final IconData icon;
  final double size;
  final double? iconSize;
  final Color? color;
  final double? blur;
  final double? blurSigmaY;

  @override
  Widget build(BuildContext context) {
    final theme = GlassThemeScope.of(context);
    // Sin BackdropFilter: decenas de íconos en pantalla multiplicarían el
    // coste de GPU. Fondo translúcido oscuro + borde sutil de 1 px.
    final iconColor = color ?? theme.textPrimary;
    final radius = BorderRadius.circular(size * 0.36);
    return SizedBox(
      width: size,
      height: size,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              theme.glassTintColor.withValues(
                alpha: theme.glassOpacityStart.clamp(0.82, 0.94),
              ),
              theme.glassTintColor.withValues(
                alpha: theme.glassOpacityEnd.clamp(0.80, 0.92),
              ),
            ],
          ),
          border: Border.all(color: theme.borderColor, width: 1.0),
        ),
        child: Icon(icon, size: iconSize ?? size * 0.46, color: iconColor),
      ),
    );
  }
}

/// Botón de ícono con efecto Crystal Glass y tooltip.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 44,
    this.iconSize,
    this.color = AppTheme.ivory,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final double? iconSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(size * 0.36),
    );

    Widget button = Opacity(
      opacity: onPressed == null ? 0.35 : 1,
      child: Material(
        color: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          onTap: onPressed,
          splashColor: AppTheme.accent.withValues(alpha: 0.18),
          highlightColor: AppColors.cautiousBlue.withValues(alpha: 0.06),
          child: GlassIcon(
            icon: icon,
            size: size,
            iconSize: iconSize,
            color: color,
          ),
        ),
      ),
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      button = Tooltip(message: tooltip!, child: button);
    }
    return Semantics(button: true, label: tooltip, child: button);
  }
}

/// Campo de texto translúcido con ícono de cristal integrado.
class GlassTextField extends StatelessWidget {
  const GlassTextField({
    super.key,
    this.controller,
    this.initialValue,
    this.focusNode,
    required this.hint,
    this.icon,
    this.suffix,
    this.obscureText = false,
    this.keyboardType,
    this.textInputAction,
    this.maxLines = 1,
    this.minLines = 1,
    this.onChanged,
    this.onSubmitted,
    this.validator,
    this.inputFormatters,
    this.enabled = true,
    this.autofocus = false,
    this.contentPadding,
  });

  final TextEditingController? controller;
  final String? initialValue;
  final FocusNode? focusNode;
  final String hint;
  final IconData? icon;
  final Widget? suffix;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int maxLines;
  final int minLines;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final String? Function(String?)? validator;
  final List<TextInputFormatter>? inputFormatters;
  final bool enabled;
  final bool autofocus;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final multiline = maxLines > 1;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppTheme.glassBorder),
    );

    return TextFormField(
      controller: controller,
      initialValue: initialValue,
      focusNode: focusNode,
      style: const TextStyle(color: AppTheme.ivory, fontSize: 16),
      cursorColor: AppTheme.emeraldGlow,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      maxLines: maxLines,
      minLines: minLines,
      onChanged: onChanged,
      onFieldSubmitted: onSubmitted,
      validator: validator,
      inputFormatters: inputFormatters,
      enabled: enabled,
      autofocus: autofocus,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          color: AppTheme.mint.withValues(alpha: 0.62),
          fontSize: 14.5,
        ),
        filled: true,
        fillColor: AppTheme.velvetSurface.withValues(alpha: 0.72),
        contentPadding:
            contentPadding ??
            EdgeInsets.symmetric(horizontal: 14, vertical: multiline ? 14 : 17),
        prefixIcon: icon == null
            ? null
            : Padding(
                padding: EdgeInsets.only(
                  left: 8,
                  right: 6,
                  top: multiline ? 8 : 0,
                ),
                child: GlassIcon(
                  icon: icon!,
                  size: 36,
                  iconSize: 18,
                  color: AppTheme.mint,
                ),
              ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 52,
          minHeight: 52,
        ),
        suffixIcon: suffix == null
            ? null
            : Padding(padding: const EdgeInsets.only(right: 8), child: suffix),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 48,
          minHeight: 48,
        ),
        border: border,
        enabledBorder: border,
        disabledBorder: border,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            // Acento del modo activo al escribir / al llenar la IA.
            color: AppTheme.accentActual.withValues(alpha: 0.9),
            width: 1.6,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: AppTheme.terracotta.withValues(alpha: 0.80),
          ),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(
            color: AppTheme.terracottaLight.withValues(alpha: 0.95),
            width: 1.6,
          ),
        ),
        errorStyle: TextStyle(
          color: AppTheme.terracottaLight.withValues(alpha: 0.95),
          fontSize: 12.5,
        ),
      ),
    );
  }
}
