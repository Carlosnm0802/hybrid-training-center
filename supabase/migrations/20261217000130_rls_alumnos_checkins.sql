-- SEC-04: RLS por rol en alumnos y checkins (matriz en docs/permisos.md).
--
-- - Se reemplazan las políticas "FOR ALL ... USING (true)" del esquema inicial
--   por una política por operación, solo para authenticated.
-- - (select public.mi_rol()) va entre paréntesis con select para que Postgres
--   lo evalúe una vez por consulta y no una vez por fila.
-- - Una cuenta sin fila en public.usuarios tiene mi_rol() = null: no cumple
--   ninguna condición, así que no ve ni escribe nada.
-- - Sin políticas DELETE: nadie borra alumnos ni check-ins (baja lógica, SEC-06).
-- - No se tocan pagos ni usuarios (SEC-05).

-- ==========================================
-- alumnos
-- ==========================================
drop policy "Usuarios autenticados pueden gestionar alumnos" on public.alumnos;

-- Filas 1–3 de la matriz: los tres roles ven alumnos completos.
create policy "alumnos_select_staff"
on public.alumnos for select
to authenticated
using ((select public.mi_rol()) in ('admin', 'recepcion', 'coach'));

-- Fila 4: alta de alumnos solo admin y recepcion.
create policy "alumnos_insert_admin_recepcion"
on public.alumnos for insert
to authenticated
with check ((select public.mi_rol()) in ('admin', 'recepcion'));

-- Fila 5: editar alumnos solo admin y recepcion.
-- Pendiente SEC-06: restringir el cambio de `activo` (fila 6) solo a admin.
create policy "alumnos_update_admin_recepcion"
on public.alumnos for update
to authenticated
using ((select public.mi_rol()) in ('admin', 'recepcion'))
with check ((select public.mi_rol()) in ('admin', 'recepcion'));

-- ==========================================
-- checkins
-- ==========================================
drop policy "Usuarios autenticados pueden gestionar checkins" on public.checkins;

-- Fila 8: los tres roles ven el historial de check-ins.
create policy "checkins_select_staff"
on public.checkins for select
to authenticated
using ((select public.mi_rol()) in ('admin', 'recepcion', 'coach'));

-- Fila 7: los tres roles registran check-in, siempre a su propio nombre
-- (registrado_por = auth.uid()); nadie registra en nombre de otro.
-- Temporal hasta SEC-16 (RPC registrar_checkin).
create policy "checkins_insert_staff_propio"
on public.checkins for insert
to authenticated
with check (
  (select public.mi_rol()) in ('admin', 'recepcion', 'coach')
  and registrado_por = (select auth.uid())
);
