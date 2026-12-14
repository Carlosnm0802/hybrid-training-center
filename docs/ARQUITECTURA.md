# Arquitectura objetivo — v1.1

## Decisión

Se mejora la v1; no se reescribe ni se cambia de framework.

- **Sin React/Next:** los problemas de la v1 están en la base de datos, no en la capa de UI. Un framework no los resuelve y costaría el tiempo de las correcciones de seguridad.
- **Sí:** lógica de negocio en Postgres, entorno local con Supabase CLI, Vite con módulos ES (sin framework), una capa de servicios y tipos ligeros con JSDoc.

## Principios

1. **La base de datos es la fuente de verdad y de las reglas.** Montos, vigencias, folios y permisos se calculan en funciones SQL (`security definer`, `auth.uid()`), nunca en el navegador.
2. **El front no escribe tablas directamente** en pagos ni en vigencias: solo llama RPCs (`crear_pago_htc`, `editar_pago_htc`, `registrar_checkin`).
3. **RLS por rol** con `mi_rol()`; ningún DELETE sobre pagos; baja lógica de alumnos (`activo`).
4. **Todo cambio de BD es una migración** en `supabase/migrations/`, probada en local antes de aplicarse.
5. **Nada de HTML con datos sin escapar** (`escapeHtml()`), nada de `onclick` inline.

## Estructura

```
src/
  pages/        alumnos.js, checkin.js, dashboard.js, auth.js   ← solo DOM y eventos
  services/     alumnos.js, pagos.js, checkin.js                ← único lugar que usa supabase
  lib/          fechas.js, html.js, estado.js                   ← funciones puras con pruebas
  supabaseClient.js                                             ← lee VITE_SUPABASE_URL / KEY
supabase/
  migrations/   001_schema.sql, 002_rls_roles.sql, 003_planes.sql, 004_rpc_cobro.sql…
  tests/        permisos.sql, rpc_cobro.sql
docs/           AUDITORIA.md, ARQUITECTURA.md, BACKLOG.md, permisos.md
.env.example
```

## Flujo de un cobro (v1.1)

```
pages/alumnos.js ──► services/pagos.js ──► rpc crear_pago_htc(alumno, plan, inscripcion)
                                              ├─ valida rol con mi_rol()
                                              ├─ toma precio y días de `planes`
                                              ├─ inserta pago con folio y registrado_por = auth.uid()
                                              └─ actualiza vigencia del alumno (misma transacción,
                                                 base = max(hoy MX, vigencia actual))
```

## Entornos

| Entorno | Supabase | Front |
|---|---|---|
| Local | `supabase start` | `npm run dev` |
| Demo (portafolio) | proyecto demo con datos falsos | GitHub Pages del repo público |
| Producción (gimnasio) | proyecto separado | build con `.env` de producción |
