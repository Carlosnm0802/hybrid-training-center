-- SEC-05: prueba de RLS en pagos y usuarios, y permisos de crear_pago_htc
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/rls_pagos_usuarios.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- No depende de los datos que ya haya en la BD (SEC-19): los conteos de lo
-- que sí se ve se filtran por los ids que crea la prueba; «ve 0» se cuenta
-- sobre toda la tabla.
--
-- SEC-19 (permisos por rol): sin rol no lee usuarios, pagos ni la bitácora
-- (§2); nadie, ni coach, hace UPDATE directo en pagos (§4); nadie inserta
-- pagos sin la RPC ni los borra, tampoco sin rol ni anon (§5). Coach y
-- recepción tampoco editan por la RPC: editar_pago.sql, caso 11.
--
-- Ojo: un SELECT/UPDATE/DELETE filtrado por RLS no da error, solo afecta
-- 0 filas; por eso se comprueba el número de filas con GET DIAGNOSTICS.
-- Un INSERT sin política o que no cumple WITH CHECK sí da error
-- (insufficient_privilege). DELETE en pagos también: no hay GRANT (SEC-21).

begin;

-- ==========================================
-- Datos de prueba (como postgres, sin RLS)
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a2', 'recepcion.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a3', 'coach.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a4', 'sinrol.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000a5', 'nuevo.prueba@example.com');

insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000a1', 'Admin de prueba', 'admin'),
  ('00000000-0000-0000-0000-0000000000a2', 'Recepción de prueba', 'recepcion'),
  ('00000000-0000-0000-0000-0000000000a3', 'Coach de prueba', 'coach');

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Prueba', '5512345678', 'alumno.prueba@example.com', 'boxeo');

insert into public.pagos (id, folio, alumno_id, conceptos, monto_total, registrado_por) values
  ('00000000-0000-0000-0000-0000000000e1', 'PRUEBA-00001', '00000000-0000-0000-0000-0000000000c1',
   '[{"concepto":"mensual","monto":500}]', 500, '00000000-0000-0000-0000-0000000000a2');

-- ==========================================
-- 1) anon no puede ejecutar crear_pago_htc
-- ==========================================
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

do $$
begin
  perform public.crear_pago_htc(
    '00000000-0000-0000-0000-0000000000c1', '[]'::jsonb, 1, 'efectivo',
    '00000000-0000-0000-0000-0000000000a1');
  raise exception 'anon FALLÓ: pudo ejecutar crear_pago_htc';
exception
  when insufficient_privilege then
    raise notice 'Caso anon OK: no puede ejecutar crear_pago_htc (%)', sqlerrm;
end $$;

-- ==========================================
-- 2) Sin fila en usuarios: no ve usuarios ni pagos
-- ==========================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}';

do $$
declare n int;
begin
  select count(*) into n from public.usuarios;
  if n <> 0 then raise exception 'Sin rol FALLÓ: ve % usuarios', n; end if;

  select count(*) into n from public.pagos;
  if n <> 0 then raise exception 'Sin rol FALLÓ: ve % pagos', n; end if;

  select count(*) into n from public.pagos_ediciones;
  if n <> 0 then raise exception 'Sin rol FALLÓ: ve % ediciones de pagos', n; end if;

  raise notice 'Caso sin rol OK: ve 0 usuarios, 0 pagos y 0 ediciones de pagos';
end $$;

-- ==========================================
-- 3) Ver pagos: coach 0 (en toda la tabla); recepcion y admin ven el de prueba
-- ==========================================
do $$
declare
  r record;
  n int;
begin
  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a3'::uuid, 'coach',     0),
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'recepcion', 1),
      ('00000000-0000-0000-0000-0000000000a1'::uuid, 'admin',     1)
    ) as v(sub, rol, esperado)
  loop
    perform set_config('request.jwt.claims',
      json_build_object('sub', r.sub, 'role', 'authenticated')::text, true);
    if public.mi_rol() is distinct from r.rol then
      raise exception 'La sesión no es % (mi_rol = %)', r.rol, public.mi_rol();
    end if;

    if r.esperado = 0 then
      select count(*) into n from public.pagos;
    else
      select count(*) into n from public.pagos where id = '00000000-0000-0000-0000-0000000000e1';
    end if;
    if n <> r.esperado then
      raise exception '% FALLÓ: ve % pagos (esperado %)', r.rol, n, r.esperado;
    end if;
  end loop;

  raise notice 'Caso SELECT pagos OK: coach ve 0, recepcion y admin ven el pago de prueba';
end $$;

-- ==========================================
-- 4) Nadie actualiza pagos directo (SEC-12): ni recepcion, ni admin, ni coach.
--    Sin GRANT de UPDATE el error es permission denied, no «0 filas».
--    Editar un pago es solo por editar_pago_htc (pruebas en editar_pago.sql).
-- ==========================================
do $$
declare
  r record;
begin
  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'recepcion'),
      ('00000000-0000-0000-0000-0000000000a1'::uuid, 'admin'),
      ('00000000-0000-0000-0000-0000000000a3'::uuid, 'coach')
    ) as v(sub, rol)
  loop
    perform set_config('request.jwt.claims',
      json_build_object('sub', r.sub, 'role', 'authenticated')::text, true);
    if public.mi_rol() is distinct from r.rol then
      raise exception 'La sesión no es % (mi_rol = %)', r.rol, public.mi_rol();
    end if;

    begin
      update public.pagos set editado = true where id = '00000000-0000-0000-0000-0000000000e1';
      raise exception '% FALLÓ: pudo hacer UPDATE directo en pagos', r.rol;
    exception when insufficient_privilege then
      if sqlerrm not like 'permission denied for table pagos%' then
        raise exception '% FALLÓ: error inesperado (%)', r.rol, sqlerrm;
      end if;
    end;
  end loop;

  raise notice 'Caso UPDATE pagos OK: recepcion, admin y coach reciben permission denied';
end $$;

-- ==========================================
-- 5) Nadie inserta pagos directo ni borra pagos: admin, recepcion, coach,
--    autenticado sin fila en usuarios y anon. Sin GRANT de INSERT/DELETE el
--    error es permission denied. El INSERT lleva datos válidos (conceptos no
--    vacíos, monto > 0) para que el rechazo sea por permiso y no por un CHECK.
-- ==========================================
do $$
declare
  r record;
  n int;
begin
  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a1', 'authenticated', 'admin'),
      ('00000000-0000-0000-0000-0000000000a2', 'authenticated', 'recepcion'),
      ('00000000-0000-0000-0000-0000000000a3', 'authenticated', 'coach'),
      ('00000000-0000-0000-0000-0000000000a4', 'authenticated', null),
      (null,                                   'anon',          null)
    ) as v(sub, rol_db, rol)
  loop
    perform set_config('role', r.rol_db, true);
    perform set_config('request.jwt.claims',
      json_build_object('sub', r.sub, 'role', r.rol_db)::text, true);
    if r.rol_db = 'authenticated' and public.mi_rol() is distinct from r.rol then
      raise exception 'La sesión no es % (mi_rol = %)', coalesce(r.rol, 'sin rol'), public.mi_rol();
    end if;

    begin
      insert into public.pagos (folio, alumno_id, conceptos, monto_total, registrado_por)
      values ('PRUEBA-' || coalesce(r.rol, r.rol_db || '-sinrol'), '00000000-0000-0000-0000-0000000000c1',
              '[{"concepto":"mensual","monto":450}]'::jsonb, 450,
              coalesce(r.sub, '00000000-0000-0000-0000-0000000000a1')::uuid);
      raise exception '% FALLÓ: insertó un pago directo', coalesce(r.rol, r.rol_db || ' sin rol');
    exception when insufficient_privilege then
      if sqlerrm not like 'permission denied for table pagos%' then
        raise exception '% FALLÓ: error inesperado en INSERT (%)', coalesce(r.rol, r.rol_db || ' sin rol'), sqlerrm;
      end if;
    end;

    begin
      delete from public.pagos where id = '00000000-0000-0000-0000-0000000000e1';
      raise exception '% FALLÓ: tiene DELETE en pagos', coalesce(r.rol, r.rol_db || ' sin rol');
    exception when insufficient_privilege then
      if sqlerrm not like 'permission denied for table pagos%' then
        raise exception '% FALLÓ: error inesperado en DELETE (%)', coalesce(r.rol, r.rol_db || ' sin rol'), sqlerrm;
      end if;
    end;
  end loop;

  -- El pago de prueba sigue ahí y no se coló ninguno (como postgres).
  reset role;
  select count(*) into n from public.pagos where id = '00000000-0000-0000-0000-0000000000e1';
  if n <> 1 then raise exception 'DELETE FALLÓ: el pago de prueba ya no está'; end if;
  select count(*) into n from public.pagos where folio like 'PRUEBA-%' and id <> '00000000-0000-0000-0000-0000000000e1';
  if n <> 0 then raise exception 'INSERT FALLÓ: se colaron % pagos', n; end if;

  -- §6 y §7 siguen como authenticated
  perform set_config('role', 'authenticated', true);

  raise notice 'Caso INSERT/DELETE pagos OK: admin, recepcion, coach, sin rol y anon reciben permission denied';
end $$;

-- ==========================================
-- 6) recepcion y coach no insertan usuarios ni cambian su rol
-- ==========================================
do $$
declare
  r record;
  n int;
begin
  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'recepcion'),
      ('00000000-0000-0000-0000-0000000000a3'::uuid, 'coach')
    ) as v(sub, rol)
  loop
    perform set_config('request.jwt.claims',
      json_build_object('sub', r.sub, 'role', 'authenticated')::text, true);
    if public.mi_rol() is distinct from r.rol then
      raise exception 'La sesión no es % (mi_rol = %)', r.rol, public.mi_rol();
    end if;

    -- Ve usuarios (lectura permitida a staff)
    select count(*) into n from public.usuarios
    where id in ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2',
                 '00000000-0000-0000-0000-0000000000a3');
    if n <> 3 then raise exception '% FALLÓ: ve % de los 3 usuarios de prueba', r.rol, n; end if;

    begin
      insert into public.usuarios (id, nombre, rol)
      values ('00000000-0000-0000-0000-0000000000a4', 'Colado', 'admin');
      raise exception '% FALLÓ: insertó un usuario', r.rol;
    exception when insufficient_privilege then null;
    end;

    update public.usuarios set rol = 'admin' where id = r.sub;
    get diagnostics n = row_count;
    if n <> 0 then raise exception '% FALLÓ: cambió su rol (% filas)', r.rol, n; end if;

    if public.mi_rol() is distinct from r.rol then
      raise exception '% FALLÓ: su rol cambió a %', r.rol, public.mi_rol();
    end if;
  end loop;

  raise notice 'Caso usuarios recepcion/coach OK: no insertan ni cambian su rol';
end $$;

-- ==========================================
-- 7) admin sí inserta usuarios y asigna roles
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

do $$
declare n int;
begin
  insert into public.usuarios (id, nombre, rol)
  values ('00000000-0000-0000-0000-0000000000a5', 'Nuevo de prueba', 'coach');
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'admin FALLÓ: insertó % usuarios', n; end if;

  update public.usuarios set rol = 'recepcion' where id = '00000000-0000-0000-0000-0000000000a5';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'admin FALLÓ: actualizó % usuarios (esperado 1)', n; end if;

  raise notice 'Caso usuarios admin OK: inserta y asigna rol';
end $$;

rollback;
