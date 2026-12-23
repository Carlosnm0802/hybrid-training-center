-- SEC-06: prueba de ON DELETE RESTRICT y baja lógica (alumnos.activo)
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/baja_logica.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
--
-- Ojo: un UPDATE filtrado por RLS no da error, solo afecta 0 filas; por eso se
-- comprueba el número de filas con GET DIAGNOSTICS. El trigger de `activo`
-- sí da error (insufficient_privilege).

begin;

-- ==========================================
-- Datos de prueba (como postgres, sin RLS)
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a2', 'recepcion.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a3', 'coach.prueba@example.com');

insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000a1', 'Admin de prueba', 'admin'),
  ('00000000-0000-0000-0000-0000000000a2', 'Recepción de prueba', 'recepcion'),
  ('00000000-0000-0000-0000-0000000000a3', 'Coach de prueba', 'coach');

-- c1: con pago · c2: con check-in · c3: sin historial (para editar)
insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Con Pago', '5500000001', 'c1@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000000c2', 'Alumno Con Checkin', '5500000002', 'c2@example.com', 'hibrido'),
  ('00000000-0000-0000-0000-0000000000c3', 'Alumno Editable', '5500000003', 'c3@example.com', 'combo');

insert into public.pagos (id, folio, alumno_id, conceptos, monto_total, registrado_por) values
  ('00000000-0000-0000-0000-0000000000e1', 'PRUEBA-SEC06', '00000000-0000-0000-0000-0000000000c1',
   '[{"concepto":"mensual"}]', 500, '00000000-0000-0000-0000-0000000000a1');

insert into public.checkins (id, alumno_id, registrado_por) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-0000000000a1');

-- ==========================================
-- 1) postgres: borrar alumno con pagos o check-ins falla (RESTRICT)
-- ==========================================
do $$
declare n int;
begin
  begin
    delete from public.alumnos where id = '00000000-0000-0000-0000-0000000000c1';
    raise exception 'RESTRICT FALLÓ: se borró un alumno con pagos';
  exception when foreign_key_violation then null;
  end;

  select count(*) into n from public.pagos where alumno_id = '00000000-0000-0000-0000-0000000000c1';
  if n <> 1 then raise exception 'RESTRICT FALLÓ: el alumno tiene % pagos (esperado 1)', n; end if;

  begin
    delete from public.alumnos where id = '00000000-0000-0000-0000-0000000000c2';
    raise exception 'RESTRICT FALLÓ: se borró un alumno con check-ins';
  exception when foreign_key_violation then null;
  end;

  select count(*) into n from public.checkins where alumno_id = '00000000-0000-0000-0000-0000000000c2';
  if n <> 1 then raise exception 'RESTRICT FALLÓ: el alumno tiene % check-ins (esperado 1)', n; end if;

  raise notice 'Caso RESTRICT OK: no se borran alumnos con pagos o check-ins; el historial sigue ahí';
end $$;

-- ==========================================
-- 2) Un alumno nuevo nace activo
-- ==========================================
do $$
declare v boolean;
begin
  select activo into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c3';
  if v is distinct from true then raise exception 'Default FALLÓ: activo = %', v; end if;
  raise notice 'Caso default OK: alumno nuevo con activo = true';
end $$;

-- ==========================================
-- 3) recepcion: edita teléfono, pero no cambia ni fija `activo`
-- ==========================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}';

do $$
declare
  n int;
  v boolean;
begin
  if public.mi_rol() is distinct from 'recepcion' then
    raise exception 'La sesión no es recepcion (mi_rol = %)', public.mi_rol();
  end if;

  update public.alumnos set telefono = '5511111111'
  where id = '00000000-0000-0000-0000-0000000000c3';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'recepcion FALLÓ: editó teléfono en % filas (esperado 1)', n; end if;

  begin
    update public.alumnos set activo = false
    where id = '00000000-0000-0000-0000-0000000000c3';
    raise exception 'recepcion FALLÓ: pudo dar de baja a un alumno';
  exception when insufficient_privilege then null;
  end;

  select activo into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c3';
  if v is distinct from true then raise exception 'recepcion FALLÓ: activo quedó en %', v; end if;

  -- Alta ya dada de baja: no. Desde SEC-23 nadie autenticado tiene GRANT de
  -- INSERT en `activo` (permission denied antes de llegar al trigger).
  begin
    insert into public.alumnos (nombre_completo, telefono, email, modalidad, activo)
    values ('Alta inactiva', '5500000009', 'inactiva@example.com', 'boxeo', false);
    raise exception 'recepcion FALLÓ: pudo dar de alta un alumno inactivo';
  exception when insufficient_privilege then null;
  end;

  -- Alta normal: sin `activo`, nace activa por el default.
  insert into public.alumnos (nombre_completo, telefono, email, modalidad)
  values ('Alta activa', '5500000010', 'activa@example.com', 'boxeo')
  returning activo into v;
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'recepcion FALLÓ: alta activa insertó % filas', n; end if;
  if v is distinct from true then raise exception 'recepcion FALLÓ: el alta nació con activo = %', v; end if;

  raise notice 'Caso recepcion OK: edita teléfono, no cambia activo, no da de alta inactivos';
end $$;

-- ==========================================
-- 4) admin: da de baja y reactiva
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

do $$
declare
  n int;
  v boolean;
begin
  if public.mi_rol() is distinct from 'admin' then
    raise exception 'La sesión no es admin (mi_rol = %)', public.mi_rol();
  end if;

  update public.alumnos set activo = false
  where id = '00000000-0000-0000-0000-0000000000c3';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'admin FALLÓ: baja afectó % filas', n; end if;

  select activo into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c3';
  if v is distinct from false then raise exception 'admin FALLÓ: tras la baja activo = %', v; end if;

  update public.alumnos set activo = true
  where id = '00000000-0000-0000-0000-0000000000c3';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'admin FALLÓ: reactivación afectó % filas', n; end if;

  select activo into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c3';
  if v is distinct from true then raise exception 'admin FALLÓ: tras reactivar activo = %', v; end if;

  raise notice 'Caso admin OK: da de baja y reactiva';
end $$;

-- ==========================================
-- 5) coach: no cambia `activo` (RLS: 0 filas)
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a3","role":"authenticated"}';

do $$
declare n int;
begin
  if public.mi_rol() is distinct from 'coach' then
    raise exception 'La sesión no es coach (mi_rol = %)', public.mi_rol();
  end if;

  update public.alumnos set activo = false
  where id = '00000000-0000-0000-0000-0000000000c3';
  get diagnostics n = row_count;
  if n <> 0 then raise exception 'coach FALLÓ: cambió activo en % filas', n; end if;

  raise notice 'Caso coach OK: 0 filas al cambiar activo';
end $$;

rollback;
