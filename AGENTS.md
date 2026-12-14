# Instrucciones para agentes de código

Proyecto: Hybrid Training Center (gestión de membresías de un gimnasio). Lee `docs/ARQUITECTURA.md` y `docs/BACKLOG.md` antes de cambiar código.

## Reglas que no se rompen
- Trabaja un ticket a la vez (ID en `docs/BACKLOG.md`). No adelantes tickets de otras semanas sin que se pida.
- Cambios de base de datos: solo como archivo nuevo en `supabase/migrations/`. Nunca edites una migración ya aplicada.
- Montos, vigencias, folios y `registrado_por` se calculan en SQL (`auth.uid()`), nunca en el navegador.
- El front no hace INSERT/UPDATE/DELETE directo en `pagos`, ni actualiza vigencias: usa las RPC.
- Todo dato que venga de la BD y vaya a `innerHTML` pasa por `escapeHtml()`. Prohibido `onclick` inline.
- No borres datos: los alumnos se dan de baja con `activo = false`.
- No hagas commit de `.env` ni de llaves que no sean la publicable.
- Fechas de negocio en zona `America/Mexico_City`.

## Antes de dar un ticket por terminado
- Cumple el «Hecho cuando» del ticket.
- Si tocaste SQL: probado en `supabase start` (local).
- Si hay pruebas: `npm test` pasa.
