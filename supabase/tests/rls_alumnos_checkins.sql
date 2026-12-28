-- SEC-04: prueba de RLS en alumnos y checkins
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/rls_alumnos_checkins.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- No depende de los datos que ya haya en la BD (SEC-19): los conteos se
-- filtran por los ids que crea la prueba.
--
-- Ojo: un SELECT/UPDATE/DELETE filtrado por RLS no da error, solo afecta
-- 0 filas; por eso se comprueba el número de filas con GET DIAGNOSTICS.
-- Un INSERT que no cumple WITH CHECK sí da error (insufficient_privilege).
-- Sin GRANT (SEC-21: anon, y DELETE para todos) también da ese error.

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

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Prueba', '5512345678', 'alumno.prueba@example.com', 'boxeo');

insert into public.checkins (id, alumno_id, registrado_por) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000a1');

-- ==========================================
-- 1) Autenticado sin fila en usuarios: no ve ni inserta
-- ==========================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}';

do $$
declare n int;
begin
  select count(*) into n from public.alumnos;
  if n <> 0 then raise exception 'Sin rol FALLÓ: ve % alumnos', n; end if;

  select count(*) into n from public.checkins;
  if n <> 0 then raise exception 'Sin rol FALLÓ: ve % check-ins', n; end if;

  begin
    insert into public.alumnos (nombre_completo, telefono, email, modalidad)
    values ('Intruso', '5500000000', 'intruso@example.com', 'boxeo');
    raise exception 'Sin rol FALLÓ: pudo insertar un alumno';
  exception when insufficient_privilege then null;
  end;

  raise notice 'Caso sin rol OK: ve 0 alumnos y 0 check-ins, no inserta alumnos';
end $$;

-- ==========================================
-- 2) anon: no puede leer alumnos
-- ==========================================
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

do $$
begin
  perform count(*) from public.alumnos;
  raise exception 'anon FALLÓ: pudo leer alumnos';
exception when insufficient_privilege then
  raise notice 'Caso anon OK: sin permiso sobre alumnos (%)', sqlerrm;
end $$;

-- ==========================================
-- 3) coach: ve alumnos y check-ins; no inserta check-ins directo (SEC-16:
--    solo por la RPC registrar_checkin, ver checkin.sql); no escribe alumnos
-- ==========================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a3","role":"authenticated"}';

do $$
declare n int;
begin
  select count(*) into n from public.alumnos where id = '00000000-0000-0000-0000-0000000000c1';
  if n <> 1 then raise exception 'coach FALLÓ: ve % del alumno de prueba (esperado 1)', n; end if;

  -- SEC-16: sin GRANT INSERT en checkins, ni siquiera a su propio nombre
  begin
    insert into public.checkins (alumno_id, registrado_por)
    values ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000a3');
    raise exception 'coach FALLÓ: insertó un check-in directo';
  exception when insufficient_privilege then
    if sqlerrm not like 'permission denied for table checkins%' then
      raise exception 'coach FALLÓ: error inesperado %', sqlerrm;
    end if;
  end;

  -- y el INSERT rechazado no dejó otro check-in del alumno de prueba
  select count(*) into n from public.checkins where alumno_id = '00000000-0000-0000-0000-0000000000c1';
  if n <> 1 then raise exception 'coach FALLÓ: ve % check-ins del alumno de prueba (esperado 1)', n; end if;

  -- No da de alta alumnos
  begin
    insert into public.alumnos (nombre_completo, telefono, email, modalidad)
    values ('Alta de coach', '5500000001', 'alta.coach@example.com', 'boxeo');
    raise exception 'coach FALLÓ: pudo insertar un alumno';
  exception when insufficient_privilege then null;
  end;

  -- No edita alumnos (RLS filtra: 0 filas, sin error)
  update public.alumnos set telefono = '5599999999'
  where id = '00000000-0000-0000-0000-0000000000c1';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'coach FALLÓ: actualizó % alumnos', n; end if;

  raise notice 'Caso coach OK: ve alumnos y check-ins, INSERT directo en checkins da permission denied, no inserta ni edita alumnos';
end $$;

-- ==========================================
-- 4) recepcion: inserta y actualiza alumnos
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}';

do $$
declare
  n int;
  v_id uuid;
begin
  -- SEC-23: sin GRANT en `id`; lo pone la BD y se toma con returning.
  insert into public.alumnos (nombre_completo, telefono, email, modalidad)
  values ('Alta de recepción', '5500000002', 'alta.recepcion@example.com', 'hibrido')
  returning id into v_id;
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'recepcion FALLÓ: insertó % alumnos', n; end if;

  update public.alumnos set telefono = '5511111111'
  where id in ('00000000-0000-0000-0000-0000000000c1', v_id);
  get diagnostics n = row_count;
  if n <> 2 then raise exception 'recepcion FALLÓ: actualizó % alumnos (esperado 2)', n; end if;

  raise notice 'Caso recepcion OK: inserta y actualiza alumnos';
end $$;

-- ==========================================
-- 5) Nadie borra alumnos ni check-ins (admin, recepcion, coach)
-- ==========================================
do $$
declare
  r record;
begin
  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a1'::uuid, 'admin'),
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'recepcion'),
      ('00000000-0000-0000-0000-0000000000a3'::uuid, 'coach')
    ) as v(sub, rol)
  loop
    perform set_config('request.jwt.claims',
      json_build_object('sub', r.sub, 'role', 'authenticated')::text, true);

    if public.mi_rol() is distinct from r.rol then
      raise exception 'DELETE: la sesión no es % (mi_rol = %)', r.rol, public.mi_rol();
    end if;

    begin
      delete from public.checkins;
      raise exception '% FALLÓ: tiene DELETE en checkins', r.rol;
    exception when insufficient_privilege then null;
    end;

    begin
      delete from public.alumnos;
      raise exception '% FALLÓ: tiene DELETE en alumnos', r.rol;
    exception when insufficient_privilege then null;
    end;
  end loop;

  raise notice 'Caso DELETE OK: admin, recepcion y coach no pueden borrar alumnos ni check-ins';
end $$;

rollback;
