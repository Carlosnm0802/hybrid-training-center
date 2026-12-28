# Despliegue (OPS-03)

Qué se publica, dónde y cómo. Describe lo que **ya está configurado**; si
cambias algo en Cloudflare, GitHub o Supabase, actualiza este archivo.

| Qué | Dónde | Base de datos |
|---|---|---|
| App del gimnasio | Cloudflare Worker: `https://hybrid-training-center.carlosnaresmon.workers.dev` | Proyecto real de Supabase |
| Portafolio | GitHub Pages: `https://carlosnm0802.github.io/hybrid-training-center/` | Ninguna |
| Desarrollo, capturas y video | `http://localhost:8000` (o `127.0.0.1`) | Supabase local (`npx supabase start`) |

No hay proyecto de Supabase de demo: el plan gratuito permite 2 proyectos
activos y ya están en uso.

## A qué base de datos se conecta cada dominio

`js/supabaseClient.js` elige el destino por `location.hostname`, con
comparación **exacta**:

| Dominio de la página | Se conecta a |
|---|---|
| `hybrid-training-center.carlosnaresmon.workers.dev` | Proyecto real (URL y llave publicable) |
| `localhost`, `127.0.0.1` | Supabase local, `http://127.0.0.1:54321`, con la llave publicable predeterminada de la CLI |
| Cualquier otro: vistas previas de Cloudflare, `github.io`, `file://`, copias | **Nada.** No se crea el cliente, no hay peticiones a Supabase y la página muestra «Este sitio no está conectado a ninguna base de datos» |

Para conectar un dominio nuevo (por ejemplo, uno propio del gimnasio), hay
que agregarlo a mano en `HTC_DESTINOS`, en un PR. Es temporal: en ARQ-05 esto
pasa a variables `.env` por entorno.

## Cloudflare (app del gimnasio)

- **Tipo**: Worker con archivos estáticos (sin código de servidor).
- **Repositorio y rama**: este repo, rama `main`. Cada push a `main` despliega.
- **Comando de deploy**: `npx wrangler deploy`.
- **Comando de build**: ninguno.
- **Raíz**: `/`, la raíz del repo. Como el repo no tiene `wrangler.jsonc`,
  la build genera uno con `"assets": { "directory": "." }`.
- **URL de producción**: `https://hybrid-training-center.carlosnaresmon.workers.dev`, activa.
- **Vistas previas** (`*-hybrid-training-center.carlosnaresmon.workers.dev`):
  **apagadas**. Si alguien las enciende, cada vista previa abre con el aviso
  de «no conectado» y no habla con ninguna base de datos, porque su dominio
  no es el de producción.
- Cloudflare quita la extensión `.html`: `/index.html` redirige (307) a `/`
  y `/alumnos.html` a `/alumnos`. Es normal.

### Qué archivos sirve el Worker

El Worker sirve la carpeta raíz, pero **`.assetsignore`** (en la raíz, con
sintaxis de `.gitignore`) deja publicar **solo la app**:

```
/*
!/index.html
!/alta-alumno.html
!/alumnos.html
!/checkin.html
!/dashboard.html
!/js/
!/assets/
```

Primero excluye todo y luego vuelve a incluir los 5 HTML, `js/` y `assets/`.
Quedan fuera, entre otros: `docs/`, `supabase/` (migraciones, pruebas,
`config.jsonc`), `portafolio/`, `.github/`, `*.md`, `supabase_schema.sql`,
el `wrangler.jsonc` generado y el propio `.assetsignore`. `.git/` nunca se
publicó.

Antes de este cambio el Worker servía todo lo anterior. No era una fuga: el
repo es público y no tiene secretos, solo llaves publicables. Pero la app no
necesita publicar documentación interna ni migraciones.

**Cómo se comprobó en local** (sin login ni deploy):

```bash
npx wrangler@4.177.0 dev --assets . --name hybrid-training-center \
  --compatibility-date 2026-12-17 --port 8787 --ip 127.0.0.1
# en otra terminal:
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8787/js/supabaseClient.js   # 200
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8787/AGENTS.md              # 404
```

Con `.assetsignore`: los 5 HTML dan 200 (tras la redirección de `.html`),
igual que `js/` y `assets/`. `/docs/`, `/AGENTS.md`, `/supabase/migrations/`,
`/supabase/config.jsonc`, `/portafolio/` y `/wrangler.jsonc` dan 404. Sin el
archivo, `/AGENTS.md`, `/docs/operacion.md` y `/supabase/config.jsonc`
daban 200.

**Después del merge, comprobar en producción** (solo GET):

```bash
U=https://hybrid-training-center.carlosnaresmon.workers.dev
for p in index.html js/supabaseClient.js docs/ AGENTS.md supabase/migrations/ portafolio/; do
  printf '%-24s %s\n' "/$p" "$(curl -s -o /dev/null -L -w '%{http_code}' "$U/$p")"
done
```

Esperado: `/index.html` y `/js/supabaseClient.js` → `200`; `/docs/`,
`/AGENTS.md`, `/supabase/migrations/` y `/portafolio/` → `404`.

Si agregas un archivo o carpeta que la app necesita (por ejemplo,
`recibo.html` en OPS-06), **agrégalo también a `.assetsignore`** con `!/…`, o
dará 404 en producción.

## GitHub Pages (portafolio)

- **Fuente**: «GitHub Actions» (Settings → Pages → Build and deployment → Source).
- **Workflow**: `.github/workflows/portafolio.yml`.
  - Corre con un push a `main` que toque `portafolio/**` o el workflow, y a
    mano desde Actions con «Run workflow».
  - Publica **solo** la carpeta `portafolio/`, con las acciones oficiales
    `configure-pages`, `upload-pages-artifact` y `deploy-pages`.
  - Permisos: `contents: read` para todo el workflow; el job de deploy
    agrega solo `pages: write` e `id-token: write`.
- El portafolio no usa JavaScript ni Supabase, y no enlaza la URL de
  producción.

## Supabase Auth (proyecto real)

Panel → Authentication → URL Configuration. Estado comprobado el
2026-12-28 con `npx supabase@3.7.0 config diff` (solo lectura):

- **Site URL**: `https://hybrid-training-center.carlosnaresmon.workers.dev` ✅
- **Redirect URLs**: vacía. Hoy no hace falta.

El login es con email y contraseña, así que hoy no hay redirecciones. Cuando
se agreguen correos de recuperación o invitación, agrega
`https://hybrid-training-center.carlosnaresmon.workers.dev/**` a Redirect URLs.
Si cambias el dominio, cambia también la Site URL.
La política de contraseñas y la operación de cuentas están en
`docs/operacion.md`.

## Capturas y video para el portafolio

**Siempre contra Supabase local, con datos inventados. Nunca con datos del
gimnasio ni abriendo la URL de producción.**

1. `npx supabase start` y, para empezar limpio, `npx supabase db reset`.
2. Sirve la app: `python3 -m http.server 8000` en la raíz del repo, y abre
   `http://localhost:8000`. Se conecta sola a la BD local.
3. Crea un admin local: Studio (`http://127.0.0.1:54323`) → Authentication
   → Add user → Create new user, con un email inventado
   (`admin@ejemplo.com`), una contraseña de 8+ caracteres con letras y
   números, y «Auto Confirm User». Luego, en el SQL Editor del Studio:

```sql
insert into public.usuarios (id, nombre, rol)
select id, 'Admin Demo', 'admin' from auth.users where email = 'admin@ejemplo.com';

-- Alumnos inventados (teléfonos 55 0000 00xx, emails @ejemplo.com)
insert into public.alumnos (nombre_completo, telefono, email, modalidad) values
  ('Mariana Ruiz',   '5500000001', 'mariana@ejemplo.com', 'boxeo'),
  ('Diego Herrera',  '5500000002', 'diego@ejemplo.com',   'hibrido'),
  ('Sofía Castillo', '5500000003', 'sofia@ejemplo.com',   'combo'),
  ('Luis Ortega',    '5500000004', 'luis@ejemplo.com',    'boxeo');
```

4. Cobra, haz check-in y entra al tablero desde la app, como lo haría
   recepción, para que haya pagos y asistencias con folios reales de la BD
   local.
5. Antes de capturar, revisa que en pantalla solo haya `localhost` o
   `127.0.0.1` y datos inventados.
6. Guarda las imágenes y el video en `portafolio/` y reemplaza los espacios
   que dicen «captura pendiente» y «video pendiente» en
   `portafolio/index.html`.
