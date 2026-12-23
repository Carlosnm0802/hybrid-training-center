-- SEC-23: GRANT por columna en alumnos
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/columnas_alumnos.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- (Las secuencias no hacen rollback: los cobros válidos sí avanzan el folio.)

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

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Base', '5500000001', 'c1@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000000c2', 'Alumno Cobro', '5500000002', 'c2@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000000c3', 'Alumno Clase', '5500000003', 'c3@example.com', 'boxeo');

create function pg_temp.como(p_sub uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims',
    pg_catalog.json_build_object('sub', p_sub, 'role', 'authenticated')::text, true);
end;
$$;

-- Ejecuta p_sql y exige permission denied en la tabla alumnos.
create function pg_temp.denegado(p_caso text, p_sql text) returns void language plpgsql as $$
begin
  execute p_sql;
  raise exception '% FALLÓ: se permitió', p_caso using errcode = 'P0004';
exception
  when sqlstate 'P0004' then raise;
  when insufficient_privilege then
    if sqlerrm not like 'permission denied for table alumnos%' then
      raise exception '% FALLÓ: error inesperado %', p_caso, sqlerrm;
    end if;
end;
$$;

-- ==========================================
-- 1) Recepción y admin: no escriben las columnas de vigencia ni id/fecha_alta/activo al dar de alta
-- ==========================================
do $$
declare
  r record;
  c record;
  v_antes public.alumnos%rowtype;
  v_despues public.alumnos%rowtype;
  v_alumnos_antes int;
  v_alumnos_despues int;
begin
  select * into v_antes from public.alumnos where id = '00000000-0000-0000-0000-0000000000c1';
  select count(*) into v_alumnos_antes from public.alumnos;

  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'recepcion'),
      ('00000000-0000-0000-0000-0000000000a1'::uuid, 'admin')
    ) as v(sub, rol)
  loop
    perform pg_temp.como(r.sub);
    if public.mi_rol() is distinct from r.rol then
      raise exception 'La sesión no es % (mi_rol = %)', r.rol, public.mi_rol();
    end if;

    for c in
      select * from (values
        ('fecha_vigencia_hasta', 'current_date + 365'),
        ('tipo_plan_actual', '''mensual'''),
        ('clase_disponible', 'true'),
        ('id', 'gen_random_uuid()'),
        ('fecha_alta', 'now()'),
        ('activo', 'true')
      ) as v(col, val)
    loop
      perform pg_temp.denegado(r.rol || ': INSERT con ' || c.col, pg_catalog.format(
        'insert into public.alumnos (nombre_completo, telefono, email, modalidad, %I) '
        'values (''Intruso'', ''5500000099'', ''intruso@example.com'', ''boxeo'', %s)',
        c.col, c.val));
    end loop;

    for c in
      select * from (values
        ('fecha_vigencia_hasta', 'current_date + 365'),
        ('tipo_plan_actual', '''mensual'''),
        ('clase_disponible', 'true')
      ) as v(col, val)
    loop
      perform pg_temp.denegado(r.rol || ': UPDATE de ' || c.col, pg_catalog.format(
        'update public.alumnos set %I = %s where id = ''00000000-0000-0000-0000-0000000000c1''',
        c.col, c.val));
    end loop;

    -- Aunque vaya junto con una columna permitida, se rechaza todo el UPDATE.
    perform pg_temp.denegado(r.rol || ': UPDATE de teléfono + vigencia',
      'update public.alumnos set telefono = ''5512121212'', fecha_vigencia_hasta = current_date + 30 '
      'where id = ''00000000-0000-0000-0000-0000000000c1''');
  end loop;

  reset role;
  select * into v_despues from public.alumnos where id = '00000000-0000-0000-0000-0000000000c1';
  select count(*) into v_alumnos_despues from public.alumnos;
  if v_despues is distinct from v_antes then
    raise exception 'Columnas FALLÓ: el alumno base cambió';
  end if;
  if v_alumnos_despues <> v_alumnos_antes then
    raise exception 'Columnas FALLÓ: se insertaron % alumnos', v_alumnos_despues - v_alumnos_antes;
  end if;

  raise notice 'Caso columnas OK: recepcion y admin reciben permission denied al escribir vigencia, plan, clase, id, fecha_alta o activo (alta); el alumno no cambió';
end $$;

-- ==========================================
-- 2) Recepción: el alta normal y editar nombre/teléfono funcionan
-- ==========================================
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');

do $$
declare
  v_id uuid;
  n int;
  a public.alumnos%rowtype;
begin
  insert into public.alumnos (nombre_completo, telefono, email, modalidad, condicion_medica,
                              contacto_emergencia_nombre, contacto_emergencia_telefono)
  values ('Alta Normal', '5500000010', 'alta.normal@example.com', 'hibrido', 'Ninguna',
          'Mamá', '5500000011')
  returning id into v_id;

  update public.alumnos set nombre_completo = 'Alta Normal Editada', telefono = '5500000012'
  where id = v_id;
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'recepcion FALLÓ: editó % filas (esperado 1)', n; end if;

  reset role;
  select * into a from public.alumnos where id = v_id;
  if a.nombre_completo <> 'Alta Normal Editada' or a.telefono <> '5500000012' then
    raise exception 'recepcion FALLÓ: edición no guardada (% / %)', a.nombre_completo, a.telefono;
  end if;
  if a.activo is distinct from true or a.fecha_vigencia_hasta is not null
     or a.tipo_plan_actual is not null or a.clase_disponible is distinct from false
     or a.fecha_alta is null then
    raise exception 'recepcion FALLÓ: defaults del alta activo % vigencia % plan % clase % alta %',
      a.activo, a.fecha_vigencia_hasta, a.tipo_plan_actual, a.clase_disponible, a.fecha_alta;
  end if;

  raise notice 'Caso alta OK: recepcion da de alta (activo, sin vigencia ni clase) y edita nombre y teléfono';
end $$;

-- ==========================================
-- 3) activo: el admin da de baja; recepción sigue rechazada por el trigger
-- ==========================================
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');

do $$
begin
  update public.alumnos set activo = false where id = '00000000-0000-0000-0000-0000000000c1';
  raise exception 'recepcion FALLÓ: pudo dar de baja' using errcode = 'P0004';
exception
  when sqlstate 'P0004' then raise;
  when insufficient_privilege then
    if sqlerrm <> 'Solo el admin puede dar de baja o reactivar alumnos' then
      raise exception 'recepcion FALLÓ: el rechazo no vino del trigger (%)', sqlerrm;
    end if;
    raise notice 'Caso baja recepcion OK: rechazada por el trigger (%)', sqlerrm;
end $$;

select pg_temp.como('00000000-0000-0000-0000-0000000000a1');

do $$
declare
  n int;
  v boolean;
begin
  update public.alumnos set activo = false where id = '00000000-0000-0000-0000-0000000000c1';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'admin FALLÓ: baja afectó % filas', n; end if;

  reset role;
  select activo into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c1';
  if v is distinct from false then raise exception 'admin FALLÓ: activo = %', v; end if;

  raise notice 'Caso baja admin OK: activo = false';
end $$;

-- ==========================================
-- 4) Las RPC siguen cambiando la vigencia
-- ==========================================
-- Dueño y security definer de las tres RPC
do $$
declare r record;
begin
  for r in
    select p.proname, p.prosecdef, pg_catalog.pg_get_userbyid(p.proowner) as dueno
    from pg_catalog.pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('crear_pago_htc_v2', 'editar_pago_htc', 'registrar_checkin')
  loop
    if not r.prosecdef or r.dueno <> 'postgres' then
      raise exception 'RPC FALLÓ: % security definer = %, dueño %', r.proname, r.prosecdef, r.dueno;
    end if;
  end loop;
  raise notice 'Caso RPC dueño OK: las tres son security definer de postgres';
end $$;

-- Admin cobra mensual y luego edita el pago a semana
select pg_temp.como('00000000-0000-0000-0000-0000000000a1');

do $$
declare
  v_folio text;
  v_pago uuid;
  a public.alumnos%rowtype;
begin
  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c2', 'mensual', false);

  reset role;
  select * into a from public.alumnos where id = '00000000-0000-0000-0000-0000000000c2';
  if a.fecha_vigencia_hasta is distinct from public.hoy_negocio() + 30 or a.tipo_plan_actual is distinct from 'mensual' then
    raise exception 'Cobro FALLÓ: vigencia % plan %', a.fecha_vigencia_hasta, a.tipo_plan_actual;
  end if;
  select id into v_pago from public.pagos where folio = v_folio;
  perform pg_temp.como('00000000-0000-0000-0000-0000000000a1');

  perform public.editar_pago_htc(v_pago, 'semana', false, 'Era semana, no mes');

  reset role;
  select * into a from public.alumnos where id = '00000000-0000-0000-0000-0000000000c2';
  if a.fecha_vigencia_hasta is distinct from public.hoy_negocio() + 7 or a.tipo_plan_actual is distinct from 'semana' then
    raise exception 'Editar pago FALLÓ: vigencia % plan %', a.fecha_vigencia_hasta, a.tipo_plan_actual;
  end if;

  raise notice 'Caso cobro + edición OK: mensual (hoy+30) → semana (%)', a.fecha_vigencia_hasta;
end $$;

-- Recepción cobra una clase suelta; el coach hace check-in y la gasta
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');

do $$
declare
  v boolean;
  v_res jsonb;
begin
  perform public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c3', 'clase', false);
  reset role;
  select clase_disponible into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c3';
  if v is distinct from true then raise exception 'Cobro clase FALLÓ: clase_disponible = %', v; end if;

  perform pg_temp.como('00000000-0000-0000-0000-0000000000a3');
  v_res := public.registrar_checkin('00000000-0000-0000-0000-0000000000c3');

  reset role;
  select clase_disponible into v from public.alumnos where id = '00000000-0000-0000-0000-0000000000c3';
  if v is distinct from false or v_res->>'uso' <> 'clase' then
    raise exception 'Check-in FALLÓ: clase_disponible = %, uso %', v, v_res->>'uso';
  end if;

  raise notice 'Caso clase + check-in OK: clase_disponible true → false (uso %)', v_res->>'uso';
end $$;

rollback;
