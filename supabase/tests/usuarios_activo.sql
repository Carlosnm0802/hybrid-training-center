-- SEC-20: pruebas de usuarios.activo, mi_rol() y el trigger usuarios_proteger_propio
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/usuarios_activo.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- No depende de los datos que ya haya en la BD: «ve 0» se cuenta sobre toda la
-- tabla; lo demás se filtra por los ids que crea la prueba.

begin;

-- ==========================================
-- Datos de prueba
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000020a1', 'admin.activo@example.com'),
  ('00000000-0000-0000-0000-0000000020a2', 'recepcion.activo@example.com'),
  ('00000000-0000-0000-0000-0000000020a3', 'coach.activo@example.com');

insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000020a1', 'Admin activo', 'admin'),
  ('00000000-0000-0000-0000-0000000020a2', 'Recepción activo', 'recepcion'),
  ('00000000-0000-0000-0000-0000000020a3', 'Coach activo', 'coach');

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000020c1', 'Alumno Activo', '5512345678', 'alumno.activo@example.com', 'boxeo'),
  ('00000000-0000-0000-0000-0000000020c2', 'Alumno Dos', '5512345679', 'alumno.dos@example.com', 'boxeo');

-- Cambia de usuario dentro de la transacción (null = postgres).
create function pg_temp.como(p_sub uuid) returns void language plpgsql as $$
begin
  if p_sub is null then
    perform set_config('role', 'postgres', true);
    perform set_config('request.jwt.claims', '', true);
  else
    perform set_config('role', 'authenticated', true);
    perform set_config('request.jwt.claims',
      pg_catalog.json_build_object('sub', p_sub, 'role', 'authenticated')::text, true);
  end if;
end;
$$;

-- Ejecuta p_sql y exige insufficient_privilege con un mensaje como p_mensaje.
create function pg_temp.rechaza(p_caso text, p_sql text, p_mensaje text) returns void
language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when insufficient_privilege then
    if sqlerrm not like p_mensaje then
      raise exception '% FALLÓ: mensaje inesperado «%»', p_caso, sqlerrm;
    end if;
    return;
  end;
  raise exception '% FALLÓ: se aceptó', p_caso;
end;
$$;

-- ==========================================
-- 1) Activo: tiene rol, ve y cobra
-- ==========================================
do $$
declare
  n int;
  v_folio text;
begin
  perform pg_temp.como('00000000-0000-0000-0000-0000000020a2');
  if public.mi_rol() is distinct from 'recepcion' then
    raise exception 'Activo FALLÓ: mi_rol = %', public.mi_rol();
  end if;
  select count(*) into n from public.alumnos where id = '00000000-0000-0000-0000-0000000020c1';
  if n <> 1 then raise exception 'Activo FALLÓ: no ve al alumno de prueba'; end if;

  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000020c1', 'mensual', true);
  perform pg_temp.como(null);
  raise notice 'Caso activo OK: recepción tiene rol, ve alumnos y cobra (%)', v_folio;
end $$;

-- ==========================================
-- 2) Recepción y coach no desactivan a nadie (RLS: 0 filas)
-- ==========================================
do $$
declare
  v_sub uuid;
  n int;
begin
  foreach v_sub in array array['00000000-0000-0000-0000-0000000020a2', '00000000-0000-0000-0000-0000000020a3']::uuid[] loop
    perform pg_temp.como(v_sub);
    update public.usuarios set activo = false where id = '00000000-0000-0000-0000-0000000020a1';
    get diagnostics n = row_count;
    if n <> 0 then raise exception '% FALLÓ: desactivó al admin', public.mi_rol(); end if;
  end loop;
  perform pg_temp.como(null);

  select count(*) into n from public.usuarios
  where id = '00000000-0000-0000-0000-0000000020a1' and activo;
  if n <> 1 then raise exception 'RLS FALLÓ: el admin quedó inactivo'; end if;
  raise notice 'Caso RLS OK: recepción y coach no cambian activo (0 filas)';
end $$;

-- ==========================================
-- 3) Nadie se desactiva ni se cambia el rol a sí mismo
-- ==========================================
do $$
begin
  perform pg_temp.como('00000000-0000-0000-0000-0000000020a1');
  perform pg_temp.rechaza('admin se desactiva',
    'update public.usuarios set activo = false where id = ''00000000-0000-0000-0000-0000000020a1''',
    'No puedes cambiar tu propio rol ni desactivarte');
  perform pg_temp.rechaza('admin se quita el rol',
    'update public.usuarios set rol = ''coach'' where id = ''00000000-0000-0000-0000-0000000020a1''',
    'No puedes cambiar tu propio rol ni desactivarte');
  if public.mi_rol() is distinct from 'admin' then
    raise exception 'Propio FALLÓ: mi_rol = %', public.mi_rol();
  end if;

  -- Su nombre sí lo puede cambiar.
  update public.usuarios set nombre = 'Admin renombrado' where id = '00000000-0000-0000-0000-0000000020a1';
  perform pg_temp.como(null);
  raise notice 'Caso propio OK: el admin no se desactiva ni se cambia el rol; sí cambia su nombre';
end $$;

-- ==========================================
-- 4) El admin desactiva a recepción: corte inmediato
-- ==========================================
do $$
declare n int;
begin
  perform pg_temp.como('00000000-0000-0000-0000-0000000020a1');
  update public.usuarios set activo = false where id = '00000000-0000-0000-0000-0000000020a2';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'Desactivar FALLÓ: % filas', n; end if;

  -- Recepción, con el mismo JWT de antes
  perform pg_temp.como('00000000-0000-0000-0000-0000000020a2');
  if public.mi_rol() is not null then
    raise exception 'Inactivo FALLÓ: mi_rol = %', public.mi_rol();
  end if;
  select count(*) into n from public.alumnos;
  if n <> 0 then raise exception 'Inactivo FALLÓ: ve % alumnos', n; end if;
  select count(*) into n from public.pagos;
  if n <> 0 then raise exception 'Inactivo FALLÓ: ve % pagos', n; end if;
  select count(*) into n from public.usuarios;
  if n <> 0 then raise exception 'Inactivo FALLÓ: ve % usuarios', n; end if;
  select count(*) into n from public.checkins;
  if n <> 0 then raise exception 'Inactivo FALLÓ: ve % check-ins', n; end if;

  perform pg_temp.rechaza('inactivo cobra',
    'select public.crear_pago_htc_v2(''00000000-0000-0000-0000-0000000020c2'', ''mensual'', true)',
    'Tu rol no permite cobrar');
  perform pg_temp.rechaza('inactivo registra check-in',
    'select public.registrar_checkin(''00000000-0000-0000-0000-0000000020c1'')',
    'Tu rol no permite registrar check-ins');
  perform pg_temp.rechaza('inactivo da de alta alumno',
    'insert into public.alumnos (nombre_completo, telefono, email, modalidad) values (''Intruso'', ''5500000000'', ''intruso@example.com'', ''boxeo'')',
    '%row-level security%');

  perform pg_temp.como(null);
  raise notice 'Caso inactivo OK: mi_rol null, ve 0 alumnos/pagos/usuarios/check-ins, no cobra, no registra ni da de alta';
end $$;

-- ==========================================
-- 5) El historial se conserva
-- ==========================================
do $$
declare
  v_nombre text;
begin
  -- El pago del caso 1 sigue a nombre de recepción.
  if not exists (select 1 from public.pagos
                 where alumno_id = '00000000-0000-0000-0000-0000000020c1'
                   and registrado_por = '00000000-0000-0000-0000-0000000020a2') then
    raise exception 'Historial FALLÓ: el pago ya no apunta a recepción';
  end if;

  -- El admin sigue viendo quién cobró.
  perform pg_temp.como('00000000-0000-0000-0000-0000000020a1');
  select u.nombre into v_nombre
  from public.pagos p join public.usuarios u on u.id = p.registrado_por
  where p.alumno_id = '00000000-0000-0000-0000-0000000020c1';
  perform pg_temp.como(null);
  if v_nombre is distinct from 'Recepción activo' then
    raise exception 'Historial FALLÓ: el admin ve «%» como quien cobró', v_nombre;
  end if;
  raise notice 'Caso historial OK: el pago sigue a nombre de «%» y el admin lo ve', v_nombre;
end $$;

-- ==========================================
-- 6) postgres (SQL Editor) sí puede cambiar a cualquiera; reactivar
-- ==========================================
do $$
begin
  perform pg_temp.como(null);
  update public.usuarios set activo = false, rol = 'coach' where id = '00000000-0000-0000-0000-0000000020a1';
  update public.usuarios set activo = true, rol = 'admin' where id = '00000000-0000-0000-0000-0000000020a1';

  -- El admin reactiva a recepción.
  perform pg_temp.como('00000000-0000-0000-0000-0000000020a1');
  update public.usuarios set activo = true where id = '00000000-0000-0000-0000-0000000020a2';

  perform pg_temp.como('00000000-0000-0000-0000-0000000020a2');
  if public.mi_rol() is distinct from 'recepcion' then
    raise exception 'Reactivar FALLÓ: mi_rol = %', public.mi_rol();
  end if;
  if not exists (select 1 from public.alumnos where id = '00000000-0000-0000-0000-0000000020c1') then
    raise exception 'Reactivar FALLÓ: no ve al alumno de prueba';
  end if;
  perform pg_temp.como(null);
  raise notice 'Caso reactivar OK: postgres cambia rol/activo de cualquiera; recepción reactivada recupera su rol';
end $$;

rollback;
