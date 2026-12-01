# Sistema Tienda Cloud · Frontend Flutter

Aplicación Flutter (Web / móvil) con interfaz **Crystal Glass** para el sistema de
inventario y facturación. Consume la API FastAPI del backend.

## Pantallas

| Pantalla | Fondo | Configuración |
| --- | --- | --- |
| Login | `assets/images/fondo_login.jpg` | `assets/config/login_theme.json` |
| Dashboard | `assets/images/fondo_paisaje.jpg` | `assets/config/dashboard_theme.json` |

Cada pantalla carga su JSON en `initState`, crea un `ScreenTheme` y lo publica con
`GlassThemeScope`. `GlassContainer`, `GlassIcon`, botones, tarjetas y diálogos leen
de ahí el tinte, las opacidades, el desenfoque (`blur_sigma_x` / `blur_sigma_y`),
el borde y el scrim del fondo.

## Imágenes de fondo

Las rutas definitivas ya están creadas:

```
assets/images/fondo_login.jpg     ← 1000213295.jpg
assets/images/fondo_paisaje.jpg   ← 1000213294.jpg
```

Los archivos actuales son **placeholders generados** con la paleta de cada JSON.
Para usar las fotos reales, simplemente sobrescríbelos conservando el mismo nombre:

```bash
cp ~/Downloads/1000213295.jpg assets/images/fondo_login.jpg
cp ~/Downloads/1000213294.jpg assets/images/fondo_paisaje.jpg
```

Si una imagen falta o no se puede decodificar, la app muestra automáticamente un
degradado con los colores de `color_palette` del JSON correspondiente.

## Configuración visual

`glassmorphism_calibration` admite:

- `background_scrim_overlay` (`rgba(...)`)
- `glass_tint_color` (`#RRGGBB`)
- `glass_opacity_start` / `glass_opacity_end`
- `blur_sigma_x` / `blur_sigma_y`
- `border_color` (`rgba(...)`) y `border_width`
- `text_primary`, `text_secondary`, `accent_button`, `accent_highlight`

Los valores se validan con fallback: si un campo falta o es inválido se usa la
calibración por defecto de la pantalla.

## Ejecutar

```bash
flutter pub get
flutter run -d chrome
```

La URL de la API se puede configurar desde el login o al compilar:

```bash
flutter run -d chrome \
  --dart-define=API_BASE_URL=https://tu-servicio.onrender.com
```

## Compilar para producción

```bash
flutter build web --release \
  --dart-define=API_BASE_URL=https://tu-servicio.onrender.com
```

El resultado queda en `build/web/`.

> Nota: el proyecto vive en un volumen exFAT. macOS genera archivos `._*`; si
> `flutter test` falla al limpiar `build/native_assets/macos`, recrea la carpeta y
> deja un archivo vacío llamado `._native_assets.json` antes de ejecutar la prueba.
