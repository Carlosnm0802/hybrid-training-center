-- SEC-05: RLS por rol en pagos y usuarios (matriz en docs/permisos.md).
--
-- - Se reemplazan las políticas abiertas del esquema inicial por una política
--   por operación, solo para authenticated, con (select public.mi_rol())
--   para que el rol se evalúe una vez por consulta.
-- - Una cuenta sin fila en public.usuarios tiene mi_rol() = null: no ve ni
--   escribe nada.
-- - No se toca alumnos ni checkins (SEC-04).

-- ==========================================
-- pagos
-- ==========================================
drop policy "Usuarios autenticados pueden gestionar pagos" on public.pagos;

-- Filas 10 y 13: admin y recepcion ven pagos; el coach no.
create policy "pagos_select_admin_recepcion"
on public.pagos for select
to authenticated
using ((select public.mi_rol()) in ('admin', 'recepcion'));

-- Fila 9: sin política INSERT. Los pagos entran solo por la RPC
-- public.crear_pago_htc (security definer), nunca con INSERT directo.

-- Fila 11: editar pagos solo admin.
-- TEMPORAL: esta política se elimina en SEC-11, cuando exista la RPC
-- editar_pago_htc (con motivo y bitácora) y el front deje de hacer UPDATE directo.
create policy "pagos_update_admin_temporal"
on public.pagos for update
to authenticated
using ((select public.mi_rol()) = 'admin')
with check ((select public.mi_rol()) = 'admin');

-- Fila 12: sin política DELETE. Nadie borra pagos; se corrigen editando.

-- ==========================================
-- usuarios
-- ==========================================
drop policy "Usuarios autenticados pueden leer usuarios" on public.usuarios;

-- Los tres roles leen usuarios (nombres de quién cobró o registró un check-in).
create policy "usuarios_select_staff"
on public.usuarios for select
to authenticated
using ((select public.mi_rol()) in ('admin', 'recepcion', 'coach'));

-- Fila 15: solo admin crea usuarios y asigna roles. Sin política DELETE.
create policy "usuarios_insert_admin"
on public.usuarios for insert
to authenticated
with check ((select public.mi_rol()) = 'admin');

create policy "usuarios_update_admin"
on public.usuarios for update
to authenticated
using ((select public.mi_rol()) = 'admin')
with check ((select public.mi_rol()) = 'admin');

-- ==========================================
-- crear_pago_htc
-- ==========================================
-- El esquema inicial hizo REVOKE ... FROM PUBLIC, pero Supabase concede
-- EXECUTE a anon de forma explícita por default privileges en public, así que
-- anon seguía pudiendo llamarla. Solo authenticated la ejecuta.
-- El cuerpo de la función (validar rol, registrado_por = auth.uid(),
-- search_path vacío) se corrige en SEC-08.
revoke execute on function public.crear_pago_htc(uuid, jsonb, numeric, text, uuid) from public, anon;
grant execute on function public.crear_pago_htc(uuid, jsonb, numeric, text, uuid) to authenticated;
