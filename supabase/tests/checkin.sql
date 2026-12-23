-- SEC-16: pruebas de public.registrar_checkin
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/checkin.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- La RPC se llama como authenticated; las filas se verifican como postgres.
-- Las vigencias son relativas a public.hoy_negocio() (fecha de México).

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

insert into public.alumnos
  (id, nombre_completo, telefono, email, modalidad, fecha_vigencia_hasta, tipo_plan_actual, clase_disponible, activo)
values
  -- c1: vigente 10 días más y además con una clase guardada (no se debe gastar)
  ('00000000-0000-0000-0000-0000000000c1', 'Vigente', '5500000001', 'c1@example.com', 'boxeo',
   public.hoy_negocio() + 10, 'mensual', true, true),
  -- c2: vence hoy (México)
  ('00000000-0000-0000-0000-0000000000c2', 'Vence Hoy', '5500000002', 'c2@example.com', 'boxeo',
   public.hoy_negocio(), 'semana', false, true),
  -- c3: venció ayer, con clase suelta
  ('00000000-0000-0000-0000-0000000000c3', 'Vencido Con Clase', '5500000003', 'c3@example.com', 'boxeo',
   public.hoy_negocio() - 1, 'mensual', true, true),
  -- c4: venció hace 5 días, sin clase
  ('00000000-0000-0000-0000-0000000000c4', 'Vencido Sin Clase', '5500000004', 'c4@example.com', 'boxeo',
   public.hoy_negocio() - 5, 'mensual', false, true),
  -- c5: dado de baja, aunque con vigencia
  ('00000000-0000-0000-0000-0000000000c5', 'De Baja', '5500000005', 'c5@example.com', 'boxeo',
   public.hoy_negocio() + 10, 'mensual', true, false),
  -- c6: nunca pagó
  ('00000000-0000-0000-0000-0000000000c6', 'Sin Plan', '5500000006', 'c6@example.com', 'boxeo',
   null, null, false, true);

-- Cambia la sesión (como en las otras suites: request.jwt.claims + rol authenticated).
create function pg_temp.como(p_sub uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims',
    pg_catalog.json_build_object('sub', p_sub, 'role', 'authenticated')::text, true);
end;
$$;

-- Ejecuta un check-in que debe entrar y comprueba la fila y el alumno.
create function pg_temp.debe_entrar(
  p_caso text, p_alumno uuid, p_forzar boolean,
  p_uso text, p_alerta boolean, p_clase_despues boolean
) returns void language plpgsql as $$
declare
  v_res jsonb;
  v_usuario uuid := auth.uid();
  c public.checkins%rowtype;
  a_antes public.alumnos%rowtype;
  a public.alumnos%rowtype;
  v_rol_db text := current_user;
begin
  reset role;
  select * into a_antes from public.alumnos where id = p_alumno;
  perform set_config('role', v_rol_db, true);

  v_res := public.registrar_checkin(p_alumno, p_forzar);

  reset role;
  select * into c from public.checkins where id = (v_res->>'checkin_id')::uuid;
  select * into a from public.alumnos where id = p_alumno;
  perform set_config('role', v_rol_db, true);

  if c.id is null or c.alumno_id <> p_alumno then
    raise exception '% FALLÓ: no se insertó el check-in (%)', p_caso, v_res;
  end if;
  if v_res->>'uso' is distinct from p_uso then
    raise exception '% FALLÓ: uso % (esperado %)', p_caso, v_res->>'uso', p_uso;
  end if;
  if c.alerta_mostrada is distinct from p_alerta or (v_res->>'alerta_mostrada')::boolean is distinct from p_alerta then
    raise exception '% FALLÓ: alerta_mostrada %', p_caso, c.alerta_mostrada;
  end if;
  if c.registrado_por is distinct from v_usuario then
    raise exception '% FALLÓ: registrado_por % (sesión %)', p_caso, c.registrado_por, v_usuario;
  end if;
  if a.clase_disponible is distinct from p_clase_despues then
    raise exception '% FALLÓ: clase_disponible %', p_caso, a.clase_disponible;
  end if;
  if a.fecha_vigencia_hasta is distinct from a_antes.fecha_vigencia_hasta
     or a.tipo_plan_actual is distinct from a_antes.tipo_plan_actual then
    raise exception '% FALLÓ: cambió la vigencia o el plan', p_caso;
  end if;
  if (v_res->>'fecha_vigencia_hasta')::date is distinct from a.fecha_vigencia_hasta then
    raise exception '% FALLÓ: devolvió vigencia %', p_caso, v_res->>'fecha_vigencia_hasta';
  end if;

  raise notice '% OK: %', p_caso, v_res - 'checkin_id';
end;
$$;

-- Ejecuta un check-in que debe fallar y comprueba que no cambió nada.
create function pg_temp.debe_rechazar(
  p_caso text, p_alumno uuid, p_forzar boolean, p_estado text, p_mensaje text
) returns void language plpgsql as $$
declare
  v_checkins_antes int;
  v_checkins_despues int;
  a_antes public.alumnos%rowtype;
  a public.alumnos%rowtype;
  v_rol_db text := current_user;
begin
  reset role;
  select count(*) into v_checkins_antes from public.checkins;
  select * into a_antes from public.alumnos where id = p_alumno;
  perform set_config('role', v_rol_db, true);

  begin
    perform public.registrar_checkin(p_alumno, p_forzar);
    raise exception '% FALLÓ: el check-in se aceptó', p_caso using errcode = 'P0004';
  exception
    when sqlstate 'P0004' then raise;
    when others then
      if sqlstate <> p_estado or sqlerrm not like p_mensaje then
        raise exception '% FALLÓ: error inesperado [%] %', p_caso, sqlstate, sqlerrm;
      end if;
      raise notice '% OK: rechazado [%] %', p_caso, sqlstate, sqlerrm;
  end;

  reset role;
  select count(*) into v_checkins_despues from public.checkins;
  select * into a from public.alumnos where id = p_alumno;
  perform set_config('role', v_rol_db, true);

  if v_checkins_despues <> v_checkins_antes then
    raise exception '% FALLÓ: el rechazo insertó un check-in', p_caso;
  end if;
  if a is distinct from a_antes then
    raise exception '% FALLÓ: el rechazo cambió al alumno', p_caso;
  end if;
end;
$$;

-- ==========================================
-- 0) La RPC usa la fecha de México
-- ==========================================
do $$
begin
  if public.hoy_negocio() <> (pg_catalog.now() at time zone 'America/Mexico_City')::date then
    raise exception 'Hora de México FALLÓ: hoy_negocio = %', public.hoy_negocio();
  end if;
  raise notice 'Hora de México OK: hoy_negocio = % (UTC: %)',
    public.hoy_negocio(), (pg_catalog.now() at time zone 'UTC')::date;
end $$;

-- ==========================================
-- 1) anon no puede ejecutar la función
-- ==========================================
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

do $$
begin
  perform public.registrar_checkin('00000000-0000-0000-0000-0000000000c1');
  raise exception 'anon FALLÓ: pudo registrar';
exception
  when insufficient_privilege then
    if sqlerrm not like 'permission denied for function%' then
      raise exception 'anon FALLÓ: llegó a entrar a la función (%)', sqlerrm;
    end if;
    raise notice 'anon OK: sin EXECUTE';
end $$;

-- ==========================================
-- 2) Sin fila en usuarios: rechazo
-- ==========================================
select pg_temp.como('00000000-0000-0000-0000-0000000000a4');
select pg_temp.debe_rechazar('Sin rol', '00000000-0000-0000-0000-0000000000c1', false,
  '42501', 'Tu rol no permite registrar check-ins');

-- ==========================================
-- 3) Vigencia: coach, recepcion y admin entran; la clase guardada no se toca
-- ==========================================
select pg_temp.como('00000000-0000-0000-0000-0000000000a3');
select pg_temp.debe_entrar('Coach con vigencia', '00000000-0000-0000-0000-0000000000c1', false,
  'vigencia', false, true);
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');
select pg_temp.debe_entrar('Recepcion con vigencia', '00000000-0000-0000-0000-0000000000c1', false,
  'vigencia', false, true);
select pg_temp.como('00000000-0000-0000-0000-0000000000a1');
select pg_temp.debe_entrar('Admin con vigencia', '00000000-0000-0000-0000-0000000000c1', false,
  'vigencia', false, true);

-- Dos (aquí tres) check-ins el mismo día se permiten.
do $$
declare n int;
begin
  reset role;
  select count(*) into n from public.checkins
  where alumno_id = '00000000-0000-0000-0000-0000000000c1'
    and public.hoy_negocio(fecha_hora) = public.hoy_negocio();
  if n <> 3 then raise exception 'Mismo día FALLÓ: % check-ins (esperado 3)', n; end if;
  raise notice 'Mismo día OK: % check-ins hoy del mismo alumno', n;
end $$;

-- p_forzar con vigencia activa: se ignora, sin alerta.
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');
select pg_temp.debe_entrar('Forzar con vigencia', '00000000-0000-0000-0000-0000000000c1', true,
  'vigencia', false, true);

-- ==========================================
-- 4) Vence hoy (México): entra
-- ==========================================
select pg_temp.como('00000000-0000-0000-0000-0000000000a3');
select pg_temp.debe_entrar('Vence hoy', '00000000-0000-0000-0000-0000000000c2', false,
  'vigencia', false, false);

-- ==========================================
-- 5) Vencido con clase: entra y la gasta (también el coach)
-- ==========================================
select pg_temp.debe_entrar('Coach, vencido con clase', '00000000-0000-0000-0000-0000000000c3', false,
  'clase', false, false);
-- Ya no tiene clase: el segundo intento se rechaza.
select pg_temp.debe_rechazar('Clase ya usada', '00000000-0000-0000-0000-0000000000c3', false,
  'P0001', '%no tiene vigencia activa ni clase disponible%');

-- ==========================================
-- 6) Vencido sin clase y sin plan: rechazo
-- ==========================================
select pg_temp.debe_rechazar('Vencido sin clase', '00000000-0000-0000-0000-0000000000c4', false,
  'P0001', 'Vencido Sin Clase no tiene vigencia activa ni clase disponible: requiere pago');
select pg_temp.como('00000000-0000-0000-0000-0000000000a1');
select pg_temp.debe_rechazar('Sin plan', '00000000-0000-0000-0000-0000000000c6', false,
  'P0001', '%requiere pago');

-- ==========================================
-- 7) p_forzar
-- ==========================================
-- coach: no puede forzar
select pg_temp.como('00000000-0000-0000-0000-0000000000a3');
select pg_temp.debe_rechazar('Coach forzando', '00000000-0000-0000-0000-0000000000c4', true,
  '42501', 'Tu rol no permite dar acceso sin pago');
-- recepcion: entra con alerta, sin tocar clase ni vigencia
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');
select pg_temp.debe_entrar('Recepcion forzando', '00000000-0000-0000-0000-0000000000c4', true,
  'sin_pago', true, false);
-- admin: también puede, aunque nunca haya pagado
select pg_temp.como('00000000-0000-0000-0000-0000000000a1');
select pg_temp.debe_entrar('Admin forzando, sin plan', '00000000-0000-0000-0000-0000000000c6', true,
  'sin_pago', true, false);

-- ==========================================
-- 8) Alumno de baja: siempre rechazo, también forzando
-- ==========================================
select pg_temp.debe_rechazar('De baja', '00000000-0000-0000-0000-0000000000c5', false,
  '22023', 'El alumno está dado de baja');
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');
select pg_temp.debe_rechazar('De baja, forzando', '00000000-0000-0000-0000-0000000000c5', true,
  '22023', 'El alumno está dado de baja');

-- Alumno inexistente
select pg_temp.debe_rechazar('Alumno inexistente', '00000000-0000-0000-0000-0000000000ff', true,
  'P0002', 'El alumno no existe');

-- ==========================================
-- 9) INSERT directo en checkins: permission denied para los tres roles
-- ==========================================
do $$
declare r record;
begin
  for r in
    select * from (values
      ('00000000-0000-0000-0000-0000000000a1'::uuid, 'admin'),
      ('00000000-0000-0000-0000-0000000000a2'::uuid, 'recepcion'),
      ('00000000-0000-0000-0000-0000000000a3'::uuid, 'coach')
    ) as v(sub, rol)
  loop
    perform pg_temp.como(r.sub);
    begin
      insert into public.checkins (alumno_id, registrado_por)
      values ('00000000-0000-0000-0000-0000000000c1', r.sub);
      raise exception '% FALLÓ: pudo insertar directo en checkins', r.rol;
    exception when insufficient_privilege then
      if sqlerrm not like 'permission denied for table checkins%' then
        raise exception '% FALLÓ: error inesperado %', r.rol, sqlerrm;
      end if;
    end;
  end loop;
  raise notice 'INSERT directo OK: admin, recepcion y coach reciben permission denied';
end $$;

rollback;
