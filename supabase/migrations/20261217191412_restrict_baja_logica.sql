-- SEC-06: ON DELETE RESTRICT + baja lógica de alumnos (matriz en docs/permisos.md, fila 6).
--
-- - pagos.alumno_id y checkins.alumno_id pasan de ON DELETE CASCADE a
--   ON DELETE RESTRICT: borrar un alumno con historial falla en vez de borrar
--   en cascada sus pagos y check-ins.
-- - alumnos.activo: los alumnos se dan de baja con activo = false, nunca se borran.
-- - Trigger: solo el admin fija o cambia `activo` (fila 6).
--
-- Nota sobre SEC-04: el comentario "Pendiente SEC-06" de la política
-- alumnos_update_admin_recepcion (migración 20261217000130) queda resuelto aquí.
-- La política sigue permitiendo a admin y recepcion editar alumnos (fila 5); el
-- cambio de `activo` lo restringe el trigger alumnos_validar_activo, porque RLS
-- no puede comparar el valor viejo con el nuevo de una columna.

-- ==========================================
-- 1) FKs a alumnos: CASCADE -> RESTRICT
-- ==========================================
-- El nombre de cada constraint se busca en pg_constraint (no se asume), para que
-- funcione igual en local y en el proyecto existente aunque los nombres difieran.
do $$
declare
  t text;
  fk_name text;
  n int;
begin
  foreach t in array array['pagos', 'checkins'] loop
    select count(*), min(c.conname)
      into n, fk_name
    from pg_catalog.pg_constraint c
    where c.contype = 'f'
      and c.conrelid = pg_catalog.format('public.%I', t)::regclass
      and c.confrelid = 'public.alumnos'::regclass
      and c.conkey = array[(
        select a.attnum from pg_catalog.pg_attribute a
        where a.attrelid = pg_catalog.format('public.%I', t)::regclass
          and a.attname = 'alumno_id'
      )];

    if n <> 1 then
      raise exception 'SEC-06: se esperaba 1 FK de public.%.alumno_id a alumnos, hay %', t, n;
    end if;

    execute pg_catalog.format('alter table public.%I drop constraint %I', t, fk_name);
    execute pg_catalog.format(
      'alter table public.%I add constraint %I foreign key (alumno_id) '
      'references public.alumnos(id) on delete restrict',
      t, fk_name);

    raise notice 'SEC-06: public.%.% ahora es ON DELETE RESTRICT', t, fk_name;
  end loop;
end $$;

-- ==========================================
-- 2) alumnos.activo
-- ==========================================
-- Los alumnos existentes quedan activos por el default.
alter table public.alumnos
  add column activo boolean not null default true;

-- ==========================================
-- 3) Solo el admin fija o cambia `activo`
-- ==========================================
-- - UPDATE: si cambia `activo` y quien lo hace no es admin, error.
-- - INSERT: un alumno nace activo; solo el admin puede darlo de alta con
--   activo = false (si no, recepcion podría crear alumnos ya dados de baja).
-- - auth.uid() null = ejecución como postgres (migraciones, consola) o con la
--   llave service_role: se permite, esos contextos ya están fuera de RLS.
-- - El coach no llega aquí en UPDATE: RLS lo filtra antes (0 filas).
--
-- security definer + search_path vacío + nombres calificados, igual que mi_rol().
create or replace function public.alumnos_validar_activo()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    return new;
  end if;

  if (tg_op = 'INSERT' and new.activo is distinct from true)
     or (tg_op = 'UPDATE' and new.activo is distinct from old.activo) then
    if (select public.mi_rol()) is distinct from 'admin' then
      raise exception 'Solo el admin puede dar de baja o reactivar alumnos'
        using errcode = 'insufficient_privilege';
    end if;
  end if;

  return new;
end;
$$;

-- Es función de trigger: nadie necesita llamarla directo.
revoke execute on function public.alumnos_validar_activo() from public, anon, authenticated;

create trigger alumnos_validar_activo
before insert or update of activo on public.alumnos
for each row
execute function public.alumnos_validar_activo();

comment on policy "alumnos_update_admin_recepcion" on public.alumnos is
  'Fila 5: admin y recepcion editan alumnos. El cambio de activo (fila 6) solo lo hace admin: trigger alumnos_validar_activo (SEC-06).';
