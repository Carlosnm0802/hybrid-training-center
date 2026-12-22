-- SEC-08: pruebas de public.crear_pago_htc_v2
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/cobro_v2.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- La RPC se llama como authenticated; las filas se verifican como postgres,
-- para no depender de los GRANT de las tablas.
-- (Las secuencias no hacen rollback: los cobros válidos sí avanzan el folio.)

begin;

-- ==========================================
-- Datos de prueba (como postgres, sin RLS)
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a2', 'recepcion.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a3', 'coach.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a4', 'sinrol.prueba@example.com');

insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000a1', 'Admin de prueba', 'admin'),
  ('00000000-0000-0000-0000-0000000000a2', 'Recepción de prueba', 'recepcion'),
  ('00000000-0000-0000-0000-0000000000a3', 'Coach de prueba', 'coach');

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad, activo) values
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Activo', '5512345678', 'activo.prueba@example.com', 'boxeo', true),
  ('00000000-0000-0000-0000-0000000000c2', 'Alumno de Baja', '5512345678', 'baja.prueba@example.com', 'boxeo', false);

-- Ejecuta un cobro que debe fallar con un SQLSTATE y mensaje concretos, y
-- comprueba que no insertó pagos ni gastó folio.
create function pg_temp.debe_rechazar(
  p_caso text, p_alumno uuid, p_plan text, p_insc boolean,
  p_estado text, p_mensaje text
) returns void language plpgsql as $$
declare
  v_folio_antes bigint;
  v_folio_despues bigint;
  v_pagos_antes int;
  v_pagos_despues int;
  v_claims text := current_setting('request.jwt.claims', true);
  v_rol_db text := current_user;
begin
  reset role;
  select last_value into v_folio_antes from public.pagos_folio_seq;
  select count(*) into v_pagos_antes from public.pagos;
  perform set_config('role', v_rol_db, true);

  begin
    perform public.crear_pago_htc_v2(p_alumno, p_plan, p_insc);
    raise exception '% FALLÓ: el cobro se aceptó', p_caso using errcode = 'P0004';
  exception
    when assert_failure then raise;
    when others then
      if sqlstate <> p_estado or sqlerrm not like p_mensaje then
        raise exception '% FALLÓ: error inesperado [%] %', p_caso, sqlstate, sqlerrm;
      end if;
      raise notice '% OK: rechazado [%] %', p_caso, sqlstate, sqlerrm;
  end;

  reset role;
  select last_value into v_folio_despues from public.pagos_folio_seq;
  select count(*) into v_pagos_despues from public.pagos;
  perform set_config('role', v_rol_db, true);

  if v_folio_despues <> v_folio_antes or v_pagos_despues <> v_pagos_antes then
    raise exception '% FALLÓ: el rechazo gastó folio o insertó un pago', p_caso;
  end if;
end;
$$;

-- ==========================================
-- 1) anon no puede ejecutar la función
-- ==========================================
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

do $$
begin
  perform public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c1', 'mensual', false);
  raise exception 'anon FALLÓ: pudo cobrar';
exception
  when insufficient_privilege then
    if sqlerrm not like 'permission denied for function%' then
      raise exception 'anon FALLÓ: llegó a entrar a la función (%)', sqlerrm;
    end if;
    raise notice 'anon OK: sin EXECUTE';
end $$;

-- ==========================================
-- 2) admin cobra un plan válido, con inscripción
-- ==========================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

do $$
declare
  v_folio text;
  p public.pagos%rowtype;
  a public.alumnos%rowtype;
begin
  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c1', 'mensual', true);
  reset role;
  select * into p from public.pagos where folio = v_folio;

  if v_folio !~ '^HTC-[0-9]{5,}$' then raise exception 'admin FALLÓ: folio %', v_folio; end if;
  if p.monto_total <> 600 then raise exception 'admin FALLÓ: monto %', p.monto_total; end if;
  if p.registrado_por <> '00000000-0000-0000-0000-0000000000a1' then
    raise exception 'admin FALLÓ: registrado_por %', p.registrado_por;
  end if;
  if p.metodo_pago <> 'efectivo' or p.editado then raise exception 'admin FALLÓ: metodo/editado'; end if;
  -- SEC-11: el concepto del plan lleva la foto de vigencia.
  if p.conceptos <> pg_catalog.jsonb_build_array(
       pg_catalog.jsonb_build_object('concepto', 'Inscripción', 'monto', 150),
       pg_catalog.jsonb_build_object('concepto', 'mensual', 'monto', 450,
         'vigencia', pg_catalog.jsonb_build_object(
           'dias', 30, 'previa', null, 'plan_previo', null,
           'hasta', public.hoy_negocio() + 30))) then
    raise exception 'admin FALLÓ: conceptos %', p.conceptos;
  end if;

  select * into a from public.alumnos where id = p.alumno_id;
  -- SEC-09: el alumno no tenía vigencia, cuenta desde hoy (México).
  if a.fecha_vigencia_hasta is distinct from public.hoy_negocio() + 30
     or a.tipo_plan_actual is distinct from 'mensual' or a.clase_disponible then
    raise exception 'admin FALLÓ: vigencia % plan % clase %',
      a.fecha_vigencia_hasta, a.tipo_plan_actual, a.clase_disponible;
  end if;

  raise notice 'admin OK: % por % con inscripción, vigencia %', v_folio, p.monto_total, a.fecha_vigencia_hasta;
end $$;

set local role authenticated;

-- ==========================================
-- 3) recepcion cobra (fila 9), sin inscripción
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}';

do $$
declare
  v_folio text;
  p public.pagos%rowtype;
begin
  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c1', 'semana', false);
  reset role;
  select * into p from public.pagos where folio = v_folio;

  if p.monto_total <> 150 or pg_catalog.jsonb_array_length(p.conceptos) <> 1 then
    raise exception 'recepcion FALLÓ: % %', p.monto_total, p.conceptos;
  end if;
  if p.registrado_por <> '00000000-0000-0000-0000-0000000000a2' then
    raise exception 'recepcion FALLÓ: registrado_por %', p.registrado_por;
  end if;

  raise notice 'recepcion OK: % por %', v_folio, p.monto_total;
end $$;

set local role authenticated;

-- ==========================================
-- 4) coach y cuenta sin fila en usuarios no cobran
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a3","role":"authenticated"}';
select pg_temp.debe_rechazar('coach', '00000000-0000-0000-0000-0000000000c1', 'mensual', false,
  '42501', 'Tu rol no permite cobrar');

set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}';
select pg_temp.debe_rechazar('sin fila en usuarios', '00000000-0000-0000-0000-0000000000c1', 'mensual', false,
  '42501', 'Tu rol no permite cobrar');

set local request.jwt.claims = '{"role":"authenticated"}';
select pg_temp.debe_rechazar('sin auth.uid()', '00000000-0000-0000-0000-0000000000c1', 'mensual', false,
  '42501', 'Sesión no válida%');

-- ==========================================
-- 5) Datos inválidos (como recepcion)
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select pg_temp.debe_rechazar('plan inexistente', '00000000-0000-0000-0000-0000000000c1', 'anual', false,
  'P0002', 'El plan no existe');
select pg_temp.debe_rechazar('inscripcion como plan', '00000000-0000-0000-0000-0000000000c1', 'inscripcion', false,
  'P0002', 'El plan no existe');
select pg_temp.debe_rechazar('alumno inactivo', '00000000-0000-0000-0000-0000000000c2', 'mensual', false,
  '22023', 'El alumno está dado de baja');
select pg_temp.debe_rechazar('alumno inexistente', '00000000-0000-0000-0000-0000000000cf', 'mensual', false,
  'P0002', 'El alumno no existe');
select pg_temp.debe_rechazar('alumno null', null, 'mensual', false, '22004', 'Faltan datos%');
select pg_temp.debe_rechazar('plan null', '00000000-0000-0000-0000-0000000000c1', null, false, '22004', 'Faltan datos%');
select pg_temp.debe_rechazar('inscripción null', '00000000-0000-0000-0000-0000000000c1', 'mensual', null, '22004', 'Faltan datos%');

-- ==========================================
-- 6) Plan e inscripción inactivos
-- ==========================================
reset role;
update public.planes set activo = false where codigo in ('combo', 'inscripcion');
set local role authenticated;

select pg_temp.debe_rechazar('plan inactivo', '00000000-0000-0000-0000-0000000000c1', 'combo', false,
  '22023', 'El plan está inactivo');
select pg_temp.debe_rechazar('inscripción inactiva', '00000000-0000-0000-0000-0000000000c1', 'mensual', true,
  '22023', 'La inscripción no está disponible');

-- ==========================================
-- 7) El precio sale de planes
-- ==========================================
reset role;
update public.planes set precio = 475.50 where codigo = 'mensual';
set local role authenticated;

do $$
declare v_folio text; v_monto numeric;
begin
  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c1', 'mensual', false);
  reset role;
  select monto_total into v_monto from public.pagos where folio = v_folio;
  if v_monto <> 475.50 then raise exception 'precio FALLÓ: monto %', v_monto; end if;
  raise notice 'precio desde planes OK: % por %', v_folio, v_monto;
end $$;

-- ==========================================
-- 8) El folio no se recorta después de 99999
-- ==========================================
-- setval no hace rollback: se guarda el valor y se restaura al final.
reset role;
create temp table folio_original on commit drop as
  select last_value, is_called from public.pagos_folio_seq;
select setval('public.pagos_folio_seq', 100000, false);
set local role authenticated;

do $$
declare v_folio text;
begin
  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c1', 'clase', false);
  if v_folio <> 'HTC-100000' then raise exception 'folio largo FALLÓ: %', v_folio; end if;
  raise notice 'folio largo OK: %', v_folio;
end $$;

reset role;
select setval('public.pagos_folio_seq', last_value, is_called) from folio_original;

rollback;
