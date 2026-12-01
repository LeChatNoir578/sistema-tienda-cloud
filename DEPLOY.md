# Despliegue en Render (web y móvil)

Esta guía deja la app publicada en Internet con dos servicios gratuitos de Render:

| Servicio | Tipo | URL esperada |
| --- | --- | --- |
| `sistema-tienda-api-q4v7` | Web (Python/FastAPI) | `https://sistema-tienda-api-q4v7.onrender.com` |
| `sistema-tienda-web-q4v7` | Sitio estático (Flutter Web) | `https://sistema-tienda-web-q4v7.onrender.com` |

Los datos viven en **MongoDB Atlas** (capa gratuita M0), así que sobreviven a
los reinicios y despliegues de Render.

El archivo [`render.yaml`](render.yaml) ya define los dos servicios (Blueprint),
y [`scripts/render_build_web.sh`](scripts/render_build_web.sh) compila Flutter
Web e inyecta la URL de la API con `--dart-define=API_BASE_URL=...`.

---

## 1. Crear la base de datos en MongoDB Atlas (gratis)

1. Entra a <https://cloud.mongodb.com> y crea una cuenta o inicia sesión.
2. **Create** → **M0 FREE** → elige proveedor/región (por ejemplo AWS / Oregon,
   la misma región de Render) → **Create Deployment**.
3. En **Database Access** crea un usuario, por ejemplo `tienda_app`, con una
   contraseña segura (sin `@`, `:` ni `/`; o codifícala en la URL).
4. En **Network Access** agrega `0.0.0.0/0` (Render usa IPs dinámicas).
5. En **Connect** → **Drivers** copia la cadena:

   ```
   mongodb+srv://tienda_app:TU_PASSWORD@cluster0.xxxxx.mongodb.net/?retryWrites=true&w=majority
   ```

   Esa cadena es el valor de `MONGODB_URI`. No la subas al repositorio.

---

## 2. Subir el código a GitHub

El proyecto ya está listo para Git (el `.gitignore` excluye `venv/`,
`build/`, `.env` y artefactos de macOS). Desde la raíz del proyecto:

```bash
cd /Volumes/UnionSine/sistema-tienda-cloud
git init -b main
git add .
git commit -m "Sistema Tienda Cloud: API + Flutter Web listos para Render"
gh repo create sistema-tienda-cloud --private --source=. --remote=origin --push
```

> Si prefieres un repositorio público, cambia `--private` por `--public`.
> Un repo público permite desplegar sin instalar la GitHub App de Render.

---

## 3. Desplegar con el Blueprint de Render

1. Entra a <https://dashboard.render.com> e inicia sesión con GitHub.
2. **New +** → **Blueprint** → selecciona el repositorio
   `sistema-tienda-cloud` (autoriza la GitHub App si lo pide).
3. Render detecta `render.yaml` y muestra los dos servicios.
4. Completa las variables que quedaron como `sync: false`:
   - `MONGODB_URI`: la cadena de Atlas del paso 1.
   - `ADMIN_PASSWORD`: la contraseña del administrador (no uses `admin123` en
     producción).
5. Pulsa **Apply**. El primer build del frontend tarda varios minutos porque
   descarga el SDK de Flutter.

También puedes abrir directamente el flujo de Blueprint con:

```
https://render.com/deploy?repo=https://github.com/TU_USUARIO/sistema-tienda-cloud
```

---

## 4. Verificar

```bash
# La API debe responder "ok" y "connected"
curl https://sistema-tienda-api-q4v7.onrender.com/api/v1/health

# La app debe devolver 200
curl -I https://sistema-tienda-web-q4v7.onrender.com
```

En la app entra con:

- **Usuario:** `admin`
- **Contraseña:** el valor de `ADMIN_PASSWORD` (si no lo cambiaste, `admin123`)
- **Servidor:** se toma automáticamente de `API_BASE_URL`; no hace falta
  escribirlo.

---

## 5. Usarla en el móvil

1. Abre `https://sistema-tienda-web-q4v7.onrender.com` en Chrome (Android) o Safari
   (iPhone).
2. Menú del navegador → **Agregar a la pantalla de inicio**. Al ser una PWA con
   HTTPS queda como una app con ícono propio.
3. La sesión se guarda en el dispositivo, igual que en escritorio.

---

## Notas importantes

- **Capa gratuita de Render:** el servicio de la API se suspende tras ~15
  minutos sin uso. La primera petición puede tardar 30–60 segundos en
  despertarlo; después responde normal. El sitio estático no se suspende.
- **Cambiar la URL de la API:** si Render le agrega un sufijo al nombre
  (`sistema-tienda-api-q4v7-xxxx`), edita la variable `API_BASE_URL` del servicio
  `sistema-tienda-web-q4v7` y vuelve a desplegarlo.
- **Cambiar la contraseña del admin:** se define con `ADMIN_PASSWORD` al crear
  la base por primera vez. Si ya existe el usuario, cámbiala desde la base o
  borra la colección `usuarios` y reinicia el servicio para que se vuelva a
  sembrar.
- **CORS:** la API permite cualquier origen (`*`) porque el JWT viaja en el
  header `Authorization`, no en cookies.
- **Secretos:** nunca subas `.env`, `.deploy.env` ni la cadena de Atlas al
  repositorio. Render los guarda cifrados como variables de entorno.
