-- SEC-09: vigencia atómica en public.crear_pago_htc_v2
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/vigencia.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- La RPC se llama como authenticated (recepcion); las filas se verifican como
-- postgres. Cada caso imprime: caso | esperada | obtenida.
-- (Las secuencias no hacen rollback: los cobros válidos sí avanzan el folio.)

begin;

-- ==========================================
-- Datos de prueba (como postgres, sin RLS)
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000b2', 'recepcion.vigencia@example.com');
insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000b2', 'Recepción vigencia', 'recepcion');

-- hoy en México, calculado aquí sin usar hoy_negocio (referencia independiente)
create temp table ref on commit drop as
  select (now() at time zone 'America/Mexico_City')::date as hoy;

insert into public.alumnos
  (id, nombre_completo, telefono, email, modalidad, activo,
   fecha_vigencia_hasta, tipo_plan_actual, clase_disponible)
select v.id::uuid, v.nombre, '5512345678', v.correo, 'boxeo', v.activo,
       r.hoy + v.desfase, v.plan, v.clase
from ref r, (values
  ('00000000-0000-0000-0000-0000000000d1', 'Sin vigencia',        'd1@example.com', true,  null::int, null,      false),
  ('00000000-0000-0000-0000-0000000000d2', 'Con 10 días',         'd2@example.com', true,  10,        'mensual', false),
  ('00000000-0000-0000-0000-0000000000d3', 'Vencido hace 5',      'd3@example.com', true,  -5,        'mensual', false),
  ('00000000-0000-0000-0000-0000000000d4', 'Mensual activa',      'd4@example.com', true,  10,        'mensual', false),
  ('00000000-0000-0000-0000-0000000000d5', 'Clase sin vigencia',  'd5@example.com', true,  null,      null,      false),
  ('00000000-0000-0000-0000-0000000000d6', 'Inactivo',            'd6@example.com', false, 10,        'mensual', false),
  ('00000000-0000-0000-0000-0000000000d7', 'Zona horaria',        'd7@example.com', true,  null,      null,      false),
  ('00000000-0000-0000-0000-0000000000d8', 'Ya tiene clase',      'd8@example.com', true,  10,        'mensual', true),
  ('00000000-0000-0000-0000-0000000000d9', 'Atomicidad',          'd9@example.com', true,  3,         'mensual', false),
  ('00000000-0000-0000-0000-0000000000da', 'Semana planes.dias',  'da@example.com', true,  null,      null,      false),
  ('00000000-0000-0000-0000-0000000000db', 'Vence hoy',           'db@example.com', true,  0,         'semana',  false),
  ('00000000-0000-0000-0000-0000000000dc', 'Clase + mensual',     'dc@example.com', true,  null,      null,      true)
) as v(id, nombre, correo, activo, desfase, plan, clase);

-- Cobra como recepcion y compara el estado del alumno con lo esperado.
create function pg_temp.cobrar_y_verificar(
  p_caso text, p_alumno uuid, p_plan text,
  p_hasta date, p_tipo text, p_clase boolean
) returns void language plpgsql as $$
declare
  v_folio text;
  a public.alumnos%rowtype;
  v_pagos int;
begin
  set local role authenticated;
  perform set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}', true);
  v_folio := public.crear_pago_htc_v2(p_alumno, p_plan, false);
  reset role;

  select * into a from public.alumnos where id = p_alumno;
  select count(*) into v_pagos from public.pagos where folio = v_folio and alumno_id = p_alumno;

  raise notice 'TABLA | % | esperada % (%, clase %) | obtenida % (%, clase %)',
    p_caso, p_hasta, p_tipo, p_clase,
    a.fecha_vigencia_hasta, a.tipo_plan_actual, a.clase_disponible;

  if v_pagos <> 1
     or a.fecha_vigencia_hasta is distinct from p_hasta
     or a.tipo_plan_actual is distinct from p_tipo
     or a.clase_disponible is distinct from p_clase then
    raise exception '% FALLÓ', p_caso;
  end if;
end;
$$;

-- Cobro que debe fallar: ni pago, ni folio gastado, ni cambio en el alumno.
create function pg_temp.debe_rechazar(
  p_caso text, p_alumno uuid, p_plan text, p_estado text, p_mensaje text
) returns void language plpgsql as $$
declare
  v_antes jsonb;
  v_despues jsonb;
  v_folio_antes bigint;
  v_folio_despues bigint;
  v_pagos_antes int;
  v_pagos_despues int;
begin
  select to_jsonb(a) into v_antes from public.alumnos a where id = p_alumno;
  select last_value into v_folio_antes from public.pagos_folio_seq;
  select count(*) into v_pagos_antes from public.pagos where alumno_id = p_alumno;

  set local role authenticated;
  perform set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}', true);
  begin
    perform public.crear_pago_htc_v2(p_alumno, p_plan, false);
    raise exception '% FALLÓ: el cobro se aceptó', p_caso using errcode = 'P0004';
  exception
    when assert_failure then raise;
    when others then
      if sqlstate <> p_estado or sqlerrm not like p_mensaje then
        raise exception '% FALLÓ: error inesperado [%] %', p_caso, sqlstate, sqlerrm;
      end if;
  end;
  reset role;

  select to_jsonb(a) into v_despues from public.alumnos a where id = p_alumno;
  select last_value into v_folio_despues from public.pagos_folio_seq;
  select count(*) into v_pagos_despues from public.pagos where alumno_id = p_alumno;

  raise notice 'TABLA | % | esperada % (sin cambios, rechazo %) | obtenida % (pagos % → %, [%] %)',
    p_caso, v_antes->>'fecha_vigencia_hasta', p_estado,
    v_despues->>'fecha_vigencia_hasta', v_pagos_antes, v_pagos_despues, p_estado, p_mensaje;

  if v_antes <> v_despues or v_pagos_antes <> v_pagos_despues then
    raise exception '% FALLÓ: el rechazo cambió el alumno o dejó un pago', p_caso;
  end if;
  -- La falla simulada (atomicidad, P0001) ocurre después del nextval: ahí el folio
  -- sí se gasta (las secuencias no hacen rollback), por eso solo se exige que
  -- no avance cuando el rechazo es una validación previa.
  if p_estado <> 'P0001' and v_folio_despues <> v_folio_antes then
    raise exception '% FALLÓ: el rechazo gastó folio', p_caso;
  end if;
end;
$$;

-- ==========================================
-- Casos pedidos
-- ==========================================
select pg_temp.cobrar_y_verificar('1 mensual sin vigencia',
  '00000000-0000-0000-0000-0000000000d1', 'mensual', hoy + 30, 'mensual', false) from ref;

select pg_temp.cobrar_y_verificar('2 mensual con 10 días restantes',
  '00000000-0000-0000-0000-0000000000d2', 'mensual', hoy + 40, 'mensual', false) from ref;

select pg_temp.cobrar_y_verificar('3 mensual vencido hace 5 días',
  '00000000-0000-0000-0000-0000000000d3', 'mensual', hoy + 30, 'mensual', false) from ref;

select pg_temp.cobrar_y_verificar('4 clase con mensual activa',
  '00000000-0000-0000-0000-0000000000d4', 'clase', hoy + 10, 'mensual', true) from ref;

select pg_temp.cobrar_y_verificar('5 clase sin vigencia',
  '00000000-0000-0000-0000-0000000000d5', 'clase', null, null, true) from ref;

select pg_temp.debe_rechazar('6 alumno inactivo',
  '00000000-0000-0000-0000-0000000000d6', 'mensual', '22023', 'El alumno está dado de baja');

-- 7) Hoy es el de México aunque en UTC ya sea el día siguiente.
--    a) Instantes fijos: 22-dic 21:00 en México = 23-dic 03:00 UTC.
do $$
declare v date;
begin
  v := public.hoy_negocio('2026-12-23 03:00:00+00');
  raise notice 'TABLA | 7a hoy_negocio(2026-12-23 03:00 UTC) | esperada 2026-12-22 | obtenida %', v;
  if v <> date '2026-12-22' then raise exception '7a FALLÓ'; end if;

  v := public.hoy_negocio('2026-12-23 05:59:59+00');
  raise notice 'TABLA | 7b hoy_negocio(2026-12-23 05:59:59 UTC) | esperada 2026-12-22 | obtenida %', v;
  if v <> date '2026-12-22' then raise exception '7b FALLÓ'; end if;

  v := public.hoy_negocio('2026-12-23 06:00:00+00');
  raise notice 'TABLA | 7c hoy_negocio(2026-12-23 06:00 UTC) | esperada 2026-12-23 | obtenida %', v;
  if v <> date '2026-12-23' then raise exception '7c FALLÓ'; end if;
end $$;

--    b) La RPC no depende de la zona de la sesión: con la sesión en UTC+14
--       (Kiritimati) la vigencia sigue saliendo del día de México.
set local timezone = 'Pacific/Kiritimati';
select pg_temp.cobrar_y_verificar('7d mensual con sesión en UTC+14 (current_date ' || current_date || ')',
  '00000000-0000-0000-0000-0000000000d7', 'mensual', hoy + 30, 'mensual', false) from ref;
reset timezone;

-- ==========================================
-- Ajuste aprobado: una sola clase disponible
-- ==========================================
select pg_temp.debe_rechazar('8 clase con clase ya disponible',
  '00000000-0000-0000-0000-0000000000d8', 'clase', '22023', 'El alumno ya tiene una clase disponible');

-- ==========================================
-- Extras
-- ==========================================
-- Un plan con días no borra una clase pagada.
select pg_temp.cobrar_y_verificar('9 mensual con clase disponible (no se pierde)',
  '00000000-0000-0000-0000-0000000000dc', 'mensual', hoy + 30, 'mensual', true) from ref;

-- «Vence hoy» sigue activo: suma desde la vigencia actual (= hoy).
select pg_temp.cobrar_y_verificar('10 semana a quien vence hoy',
  '00000000-0000-0000-0000-0000000000db', 'semana', hoy + 7, 'semana', false) from ref;

-- Los días salen de planes.dias.
update public.planes set dias = 9 where codigo = 'semana';
select pg_temp.cobrar_y_verificar('11 semana con planes.dias = 9',
  '00000000-0000-0000-0000-0000000000da', 'semana', hoy + 9, 'semana', false) from ref;

-- Atomicidad: se simula que el UPDATE del alumno falla después del INSERT del
-- pago (trigger temporal, se va con el rollback); no debe quedar ni pago ni
-- vigencia. (No se usa el CHECK de tipo_plan_actual: incluye NULL en la lista
-- y por eso acepta cualquier valor.)
create function public.falla_simulada() returns trigger language plpgsql as $$
begin
  raise exception 'Falla simulada al actualizar la vigencia' using errcode = 'P0001';
end;
$$;
create trigger falla_simulada before update on public.alumnos
  for each row when (old.id = '00000000-0000-0000-0000-0000000000d9')
  execute function public.falla_simulada();

select pg_temp.debe_rechazar('12 atomicidad (falla el update de vigencia)',
  '00000000-0000-0000-0000-0000000000d9', 'mensual', 'P0001', 'Falla simulada%');

rollback;
