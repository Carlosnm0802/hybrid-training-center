-- BUG-04: inscripción solo si el alumno no tiene pagos
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/primer_pago.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- Las RPC se llaman como authenticated; las filas se verifican como postgres.
-- Cada caso imprime: caso | esperado | obtenido.
-- (Las secuencias no hacen rollback: los cobros válidos sí avanzan el folio.)

begin;

-- ==========================================
-- Datos de prueba (como postgres, sin RLS)
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000f2', 'recepcion.primerpago@example.com'),
  ('00000000-0000-0000-0000-0000000000f3', 'coach.primerpago@example.com'),
  ('00000000-0000-0000-0000-0000000000f4', 'sinrol.primerpago@example.com');
insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000f2', 'Recepción primer pago', 'recepcion'),
  ('00000000-0000-0000-0000-0000000000f3', 'Coach primer pago', 'coach');

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000000e1', 'Nuevo con inscripción', '5512345678', 'e1@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000000e2', 'Nuevo sin inscripción', '5512345678', 'e2@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000000e3', 'Con pago previo',       '5512345678', 'e3@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000000e4', 'Solo clases sueltas',   '5512345678', 'e4@example.com', 'boxeo');

-- Cambia de usuario dentro de la transacción ('' = sin sesión, null = anon).
create function pg_temp.como(p_usuario text) returns void language plpgsql as $$
begin
  if p_usuario is null then
    perform set_config('role', 'anon', true);
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  else
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
      case when p_usuario = '' then '{"role":"authenticated"}'
           else '{"sub":"' || p_usuario || '","role":"authenticated"}' end, true);
  end if;
end;
$$;

-- requiere_inscripcion como recepcion, comparado con lo esperado.
create function pg_temp.requiere(p_caso text, p_alumno uuid, p_esperado boolean)
returns void language plpgsql as $$
declare v boolean;
begin
  perform pg_temp.como('00000000-0000-0000-0000-0000000000f2');
  v := public.requiere_inscripcion(p_alumno);
  reset role;
  raise notice 'TABLA | % | requiere_inscripcion = % | obtenido %', p_caso, p_esperado, v;
  if v is distinct from p_esperado then raise exception '% FALLÓ', p_caso; end if;
end;
$$;

-- Cobro como recepcion que debe aceptarse con el monto esperado.
create function pg_temp.cobra(p_caso text, p_alumno uuid, p_plan text, p_insc boolean, p_monto numeric)
returns void language plpgsql as $$
declare v_folio text; p public.pagos%rowtype;
begin
  perform pg_temp.como('00000000-0000-0000-0000-0000000000f2');
  v_folio := public.crear_pago_htc_v2(p_alumno, p_plan, p_insc);
  reset role;
  select * into p from public.pagos where folio = v_folio;
  raise notice 'TABLA | % | aceptado, monto % | % monto % conceptos %',
    p_caso, p_monto, v_folio, p.monto_total, p.conceptos;
  if p.monto_total is distinct from p_monto then raise exception '% FALLÓ', p_caso; end if;
end;
$$;

-- Cobro con inscripción que debe rechazarse sin dejar rastro.
create function pg_temp.rechaza_inscripcion(p_caso text, p_alumno uuid)
returns void language plpgsql as $$
declare
  v_antes jsonb; v_despues jsonb;
  v_folio_antes bigint; v_folio_despues bigint;
  v_pagos_antes int; v_pagos_despues int;
  v_error text;
begin
  select to_jsonb(a) into v_antes from public.alumnos a where id = p_alumno;
  select last_value into v_folio_antes from public.pagos_folio_seq;
  select count(*) into v_pagos_antes from public.pagos where alumno_id = p_alumno;

  perform pg_temp.como('00000000-0000-0000-0000-0000000000f2');
  begin
    perform public.crear_pago_htc_v2(p_alumno, 'mensual', true);
    raise exception '% FALLÓ: el cobro se aceptó', p_caso using errcode = 'P0004';
  exception
    when assert_failure then raise;
    when others then
      if sqlstate <> '22023' or sqlerrm <> 'El alumno ya pagó inscripción' then
        raise exception '% FALLÓ: error inesperado [%] %', p_caso, sqlstate, sqlerrm;
      end if;
      v_error := '[' || sqlstate || '] ' || sqlerrm;
  end;
  reset role;

  select to_jsonb(a) into v_despues from public.alumnos a where id = p_alumno;
  select last_value into v_folio_despues from public.pagos_folio_seq;
  select count(*) into v_pagos_despues from public.pagos where alumno_id = p_alumno;

  raise notice 'TABLA | % | rechazo [22023], sin pago ni cambios | %; pagos % → %; vigencia % → %; folio % → %',
    p_caso, v_error, v_pagos_antes, v_pagos_despues,
    v_antes->>'fecha_vigencia_hasta', v_despues->>'fecha_vigencia_hasta',
    v_folio_antes, v_folio_despues;

  if v_antes <> v_despues or v_pagos_antes <> v_pagos_despues or v_folio_antes <> v_folio_despues then
    raise exception '% FALLÓ: el rechazo dejó rastro', p_caso;
  end if;
end;
$$;

-- requiere_inscripcion que debe rechazarse con un SQLSTATE y mensaje.
create function pg_temp.requiere_rechazo(p_caso text, p_usuario text, p_alumno uuid,
  p_estado text, p_mensaje text)
returns void language plpgsql as $$
begin
  perform pg_temp.como(p_usuario);
  begin
    perform public.requiere_inscripcion(p_alumno);
    raise exception '% FALLÓ: se aceptó', p_caso using errcode = 'P0004';
  exception
    when assert_failure then raise;
    when others then
      if sqlstate <> p_estado or sqlerrm not like p_mensaje then
        raise exception '% FALLÓ: error inesperado [%] %', p_caso, sqlstate, sqlerrm;
      end if;
      raise notice 'TABLA | % | [%] % | [%] %', p_caso, p_estado, p_mensaje, sqlstate, sqlerrm;
  end;
  reset role;
end;
$$;

-- ==========================================
-- Casos
-- ==========================================
-- Sin pagos, con inscripción
select pg_temp.requiere('1 e1 sin pagos', '00000000-0000-0000-0000-0000000000e1', true);
select pg_temp.cobra('2 e1 sin pagos: mensual con inscripción', '00000000-0000-0000-0000-0000000000e1', 'mensual', true, 600);
select pg_temp.requiere('2b e1 después de pagar', '00000000-0000-0000-0000-0000000000e1', false);

-- Sin pagos, sin inscripción
select pg_temp.requiere('3a e2 sin pagos', '00000000-0000-0000-0000-0000000000e2', true);
select pg_temp.cobra('3 e2 sin pagos: mensual sin inscripción', '00000000-0000-0000-0000-0000000000e2', 'mensual', false, 450);
select pg_temp.requiere('3b e2 después de pagar', '00000000-0000-0000-0000-0000000000e2', false);

-- Con un pago previo
select pg_temp.cobra('4a e3 pago previo (mensual)', '00000000-0000-0000-0000-0000000000e3', 'mensual', false, 450);
select pg_temp.requiere('4 e3 con pago previo', '00000000-0000-0000-0000-0000000000e3', false);
select pg_temp.rechaza_inscripcion('5 e3 con pago previo: mensual con inscripción', '00000000-0000-0000-0000-0000000000e3');

-- Solo clases sueltas antes (vigencia null: el front hoy le ofrece la inscripción)
select pg_temp.cobra('6a e4 pago previo (clase suelta)', '00000000-0000-0000-0000-0000000000e4', 'clase', false, 50);
select pg_temp.requiere('6 e4 solo clases sueltas', '00000000-0000-0000-0000-0000000000e4', false);
select pg_temp.rechaza_inscripcion('7 e4 solo clases sueltas: mensual con inscripción', '00000000-0000-0000-0000-0000000000e4');

-- Permisos y datos inválidos de requiere_inscripcion
select pg_temp.requiere_rechazo('8 coach', '00000000-0000-0000-0000-0000000000f3',
  '00000000-0000-0000-0000-0000000000e1', '42501', 'Tu rol no permite cobrar');
select pg_temp.requiere_rechazo('9 sin fila en usuarios', '00000000-0000-0000-0000-0000000000f4',
  '00000000-0000-0000-0000-0000000000e1', '42501', 'Tu rol no permite cobrar');
select pg_temp.requiere_rechazo('9b sin auth.uid()', '',
  '00000000-0000-0000-0000-0000000000e1', '42501', 'Sesión no válida');
select pg_temp.requiere_rechazo('10 anon', null,
  '00000000-0000-0000-0000-0000000000e1', '42501', 'permission denied for function requiere_inscripcion');
select pg_temp.requiere_rechazo('11 alumno inexistente', '00000000-0000-0000-0000-0000000000f2',
  '00000000-0000-0000-0000-0000000000ef', 'P0002', 'El alumno no existe');
select pg_temp.requiere_rechazo('11b alumno null', '00000000-0000-0000-0000-0000000000f2',
  null, '22004', 'Falta el alumno');

rollback;
