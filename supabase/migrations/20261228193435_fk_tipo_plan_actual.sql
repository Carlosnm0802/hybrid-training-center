-- SEC-22: alumnos.tipo_plan_actual pasa de CHECK con lista fija a llave
-- foránea a public.planes(codigo).
--
-- - El CHECK de la migración inicial era
--     tipo_plan_actual IN ('clase', 'semana', 'mensual', 'combo', NULL)
--   Con NULL en la lista, para un texto que no está el IN da NULL (no false), y
--   un CHECK solo rechaza cuando da false: aceptaba cualquier texto.
-- - Con la FK, el plan actual tiene que existir en planes. Un plan nuevo con
--   días (por ejemplo 'trimestral') se crea en planes y se cobra con
--   crear_pago_htc_v2 sin tocar código ni migraciones.
-- - 'inscripcion' también está en planes, así que la FK la aceptaría: un CHECK
--   aparte la excluye. NULL (alumno sin plan) sigue permitido.
-- - ON DELETE / ON UPDATE RESTRICT: no se borra ni se renombra un plan que algún
--   alumno tenga como plan actual. Además los planes no se borran (sin
--   política DELETE en SEC-07): se retiran con activo = false.
-- - Las RPC no cambian: crear_pago_htc_v2 y editar_pago_htc solo escriben
--   códigos de planes tipo 'plan' que existen, o el plan_previo que ya estaba
--   en la BD.
--
-- Corrección a SEC-09 (20261222203325_vigencia_atomica.sql): ahí quedó como
-- PENDIENTE (SEC-22) que este CHECK «incluye NULL en la lista y por eso acepta
-- cualquier texto». Se resuelve aquí, y el mecanismo es el de arriba: el IN
-- da NULL para un valor fuera de la lista y el CHECK solo rechaza con false.
-- SEC-09 tampoco previó que la inscripción necesitara exclusión propia al
-- pasar a FK: es el paso 3.
--
-- Antes de aplicar en producción: ningún alumno puede tener un
-- tipo_plan_actual que no exista en planes o que sea 'inscripcion'. Si lo
-- hay, la FK o el CHECK fallan al validar y la migración no aplica nada.

-- ==========================================
-- 1) Quitar el CHECK viejo
-- ==========================================
-- El nombre se busca en pg_constraint (no se asume), igual que SEC-06. Se filtra
-- por columna porque SEC-17 agregó otros CHECK en alumnos.
do $$
declare
  ck_name text;
  n int;
begin
  select count(*), min(c.conname)
    into n, ck_name
  from pg_catalog.pg_constraint c
  where c.contype = 'c'
    and c.conrelid = 'public.alumnos'::regclass
    and c.conkey = array[(
      select a.attnum from pg_catalog.pg_attribute a
      where a.attrelid = 'public.alumnos'::regclass
        and a.attname = 'tipo_plan_actual'
    )];

  if n <> 1 then
    raise exception 'SEC-22: se esperaba 1 CHECK en public.alumnos.tipo_plan_actual, hay %', n;
  end if;

  execute pg_catalog.format('alter table public.alumnos drop constraint %I', ck_name);

  raise notice 'SEC-22: se quitó el CHECK public.alumnos.%', ck_name;
end $$;

-- ==========================================
-- 2) FK a planes
-- ==========================================
alter table public.alumnos
  add constraint alumnos_tipo_plan_actual_fkey
  foreign key (tipo_plan_actual) references public.planes(codigo)
  on update restrict
  on delete restrict;

-- ==========================================
-- 3) La inscripción no es un plan actual
-- ==========================================
-- NULL pasa: el <> da NULL y el CHECK no rechaza.
alter table public.alumnos
  add constraint alumnos_tipo_plan_actual_no_inscripcion
  check (tipo_plan_actual <> 'inscripcion');
