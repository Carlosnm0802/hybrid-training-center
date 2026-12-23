-- SEC-17: pruebas de los CHECK de alumnos, pagos y planes
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/checks.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- Las reglas se prueban como postgres (prueba el constraint, no los GRANT);
-- los flujos normales, como authenticated con las RPC.

begin;

-- ==========================================
-- Datos de prueba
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
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Base', '5500000001', 'c1@example.com', 'boxeo');

-- Ejecuta p_sql y exige check_violation (23514) del constraint p_constraint.
create function pg_temp.viola(p_caso text, p_sql text, p_constraint text) returns void
language plpgsql as $$
declare v_constraint text;
begin
  begin
    execute p_sql;
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint is distinct from p_constraint then
      raise exception '% FALLÓ: lo rechazó % (esperado %)', p_caso, v_constraint, p_constraint;
    end if;
    return;
  end;
  raise exception '% FALLÓ: se aceptó', p_caso;
end;
$$;

-- Ejecuta p_sql y exige que entre (1 fila).
create function pg_temp.acepta(p_caso text, p_sql text) returns void
language plpgsql as $$
declare n int;
begin
  execute p_sql;
  get diagnostics n = row_count;
  if n <> 1 then raise exception '% FALLÓ: afectó % filas', p_caso, n; end if;
exception when check_violation then
  raise exception '% FALLÓ: rechazado (%)', p_caso, sqlerrm;
end;
$$;

-- Alta como postgres con un campo cambiado respecto a un alumno válido.
create function pg_temp.alta(
  p_nombre text default 'Ana López', p_tel text default '5512345678',
  p_email text default 'ana@example.com', p_condicion text default null,
  p_contacto_nombre text default null, p_contacto_tel text default null
) returns text language sql as $$
  select pg_catalog.format(
    'insert into public.alumnos (nombre_completo, telefono, email, modalidad, condicion_medica, '
    'contacto_emergencia_nombre, contacto_emergencia_telefono) values (%L, %L, %L, ''boxeo'', %L, %L, %L)',
    p_nombre, p_tel, p_email, p_condicion, p_contacto_nombre, p_contacto_tel);
$$;

-- ==========================================
-- 1) alumnos
-- ==========================================
do $$
begin
  -- Nombre
  perform pg_temp.viola('nombre solo espacios', pg_temp.alta(p_nombre => '   '), 'alumnos_nombre_no_vacio');
  perform pg_temp.viola('nombre vacío', pg_temp.alta(p_nombre => ''), 'alumnos_nombre_no_vacio');
  perform pg_temp.viola('nombre 121', pg_temp.alta(p_nombre => repeat('a', 121)), 'alumnos_nombre_largo');
  perform pg_temp.acepta('nombre normal', pg_temp.alta(p_nombre => 'Ana López'));
  perform pg_temp.acepta('nombre 120', pg_temp.alta(p_nombre => repeat('a', 120)));

  -- Teléfono
  perform pg_temp.viola('tel con espacios', pg_temp.alta(p_tel => '55 1234 5678'), 'alumnos_telefono_10_digitos');
  perform pg_temp.viola('tel con guiones', pg_temp.alta(p_tel => '55-1234-5678'), 'alumnos_telefono_10_digitos');
  perform pg_temp.viola('tel con +52', pg_temp.alta(p_tel => '+525512345678'), 'alumnos_telefono_10_digitos');
  perform pg_temp.viola('tel 9 dígitos', pg_temp.alta(p_tel => '551234567'), 'alumnos_telefono_10_digitos');
  perform pg_temp.viola('tel 11 dígitos', pg_temp.alta(p_tel => '55123456789'), 'alumnos_telefono_10_digitos');
  perform pg_temp.acepta('tel 10 dígitos', pg_temp.alta(p_tel => '5512345678'));

  -- Teléfono de emergencia
  perform pg_temp.viola('tel emergencia 12345', pg_temp.alta(p_contacto_tel => '12345'), 'alumnos_tel_emergencia_10_digitos');
  perform pg_temp.viola('tel emergencia vacío', pg_temp.alta(p_contacto_tel => ''), 'alumnos_tel_emergencia_10_digitos');
  perform pg_temp.acepta('tel emergencia null', pg_temp.alta(p_contacto_tel => null));
  perform pg_temp.acepta('tel emergencia 10', pg_temp.alta(p_contacto_tel => '5587654321'));

  -- Email
  perform pg_temp.viola('email sin arroba', pg_temp.alta(p_email => 'sin-arroba'), 'alumnos_email_formato');
  perform pg_temp.viola('email sin dominio', pg_temp.alta(p_email => 'a@b'), 'alumnos_email_formato');
  perform pg_temp.viola('email con espacio', pg_temp.alta(p_email => 'a b@c.com'), 'alumnos_email_formato');
  perform pg_temp.viola('email dos arrobas', pg_temp.alta(p_email => 'a@b@c.com'), 'alumnos_email_formato');
  perform pg_temp.viola('email 255', pg_temp.alta(p_email => repeat('a', 243) || '@example.com'), 'alumnos_email_largo');
  perform pg_temp.acepta('email normal', pg_temp.alta(p_email => 'ana@example.com'));
  perform pg_temp.acepta('email 254', pg_temp.alta(p_email => repeat('a', 242) || '@example.com'));

  -- Condición médica
  perform pg_temp.viola('condición 501', pg_temp.alta(p_condicion => repeat('x', 501)), 'alumnos_condicion_medica_largo');
  perform pg_temp.acepta('condición 500', pg_temp.alta(p_condicion => repeat('x', 500)));
  perform pg_temp.acepta('condición null', pg_temp.alta(p_condicion => null));

  -- Nombre de contacto
  perform pg_temp.viola('contacto 121', pg_temp.alta(p_contacto_nombre => repeat('b', 121)), 'alumnos_contacto_nombre_largo');
  perform pg_temp.acepta('contacto 120', pg_temp.alta(p_contacto_nombre => repeat('b', 120)));

  -- UPDATE también se valida
  perform pg_temp.viola('update tel con espacios',
    'update public.alumnos set telefono = ''55 0000 0001'' where id = ''00000000-0000-0000-0000-0000000000c1''',
    'alumnos_telefono_10_digitos');
  perform pg_temp.viola('update nombre en blanco',
    'update public.alumnos set nombre_completo = ''  '' where id = ''00000000-0000-0000-0000-0000000000c1''',
    'alumnos_nombre_no_vacio');

  raise notice 'Caso alumnos OK: nombre, teléfonos, email y largos se rechazan si son inválidos y entran si son válidos';
end $$;

-- ==========================================
-- 2) pagos
-- ==========================================
create function pg_temp.pago(p_monto text, p_conceptos text) returns text language sql as $$
  select pg_catalog.format(
    'insert into public.pagos (folio, alumno_id, conceptos, monto_total, registrado_por) '
    'values (%L, ''00000000-0000-0000-0000-0000000000c1'', %s, %s, ''00000000-0000-0000-0000-0000000000a1'')',
    'PRUEBA-' || gen_random_uuid(), p_conceptos, p_monto);
$$;

do $$
begin
  perform pg_temp.viola('monto 0', pg_temp.pago('0', '''[{"concepto":"mensual","monto":0}]'''), 'pagos_monto_positivo');
  perform pg_temp.viola('monto -1', pg_temp.pago('-1', '''[{"concepto":"mensual","monto":-1}]'''), 'pagos_monto_positivo');
  perform pg_temp.acepta('monto 0.01', pg_temp.pago('0.01', '''[{"concepto":"mensual","monto":0.01}]'''));

  perform pg_temp.viola('conceptos []', pg_temp.pago('450', '''[]'''), 'pagos_conceptos_arreglo_no_vacio');
  perform pg_temp.viola('conceptos {}', pg_temp.pago('450', '''{}'''), 'pagos_conceptos_arreglo_no_vacio');
  perform pg_temp.viola('conceptos "x"', pg_temp.pago('450', '''"x"'''), 'pagos_conceptos_arreglo_no_vacio');
  perform pg_temp.viola('conceptos null jsonb', pg_temp.pago('450', '''null'''), 'pagos_conceptos_arreglo_no_vacio');
  perform pg_temp.acepta('conceptos normal', pg_temp.pago('450', '''[{"concepto":"mensual","monto":450}]'''));

  raise notice 'Caso pagos OK: monto <= 0 y conceptos vacíos o que no son arreglo se rechazan';
end $$;

-- ==========================================
-- 3) planes
-- ==========================================
do $$
begin
  perform pg_temp.viola('plan mensual en 0',
    'update public.planes set precio = 0 where codigo = ''mensual''', 'planes_plan_precio_positivo');
  perform pg_temp.viola('plan clase en 0',
    'update public.planes set precio = 0 where codigo = ''clase''', 'planes_plan_precio_positivo');
  perform pg_temp.acepta('inscripción en 0',
    'update public.planes set precio = 0 where codigo = ''inscripcion''');
  raise notice 'Caso planes OK: un plan no puede costar 0; la inscripción sí';
end $$;

-- ==========================================
-- 4) Flujos normales con las RPC (como authenticated)
-- ==========================================
create function pg_temp.como(p_sub uuid) returns void language plpgsql as $$
begin
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims',
    pg_catalog.json_build_object('sub', p_sub, 'role', 'authenticated')::text, true);
end;
$$;

-- Recepción da de alta como lo manda el front (teléfonos ya normalizados).
select pg_temp.como('00000000-0000-0000-0000-0000000000a2');

do $$
declare
  v_id uuid;
  v_folio text;
  v_pago uuid;
  v_res jsonb;
  p public.pagos%rowtype;
  a public.alumnos%rowtype;
begin
  insert into public.alumnos (nombre_completo, telefono, email, modalidad, condicion_medica,
                              contacto_emergencia_nombre, contacto_emergencia_telefono)
  values ('Flujo Normal', '3312345678', 'flujo@example.com', 'hibrido', 'Ninguna', null, null)
  returning id into v_id;

  -- Admin cobra mensual con inscripción (inscripción en 0 desde el caso 3).
  perform pg_temp.como('00000000-0000-0000-0000-0000000000a1');
  v_folio := public.crear_pago_htc_v2(v_id, 'mensual', true);

  reset role;
  select * into p from public.pagos where folio = v_folio;
  if p.monto_total <> 450 or pg_catalog.jsonb_array_length(p.conceptos) <> 2 then
    raise exception 'Cobro FALLÓ: monto % conceptos %', p.monto_total, p.conceptos;
  end if;

  -- Admin edita a semana.
  perform pg_temp.como('00000000-0000-0000-0000-0000000000a1');
  perform public.editar_pago_htc(p.id, 'semana', true, 'Era semana, no mes');

  reset role;
  select * into p from public.pagos where folio = v_folio;
  select * into a from public.alumnos where id = v_id;
  if p.monto_total <> 150 or a.tipo_plan_actual <> 'semana'
     or a.fecha_vigencia_hasta <> public.hoy_negocio() + 7 then
    raise exception 'Editar FALLÓ: monto % plan % vigencia %', p.monto_total, a.tipo_plan_actual, a.fecha_vigencia_hasta;
  end if;

  -- Coach hace check-in.
  perform pg_temp.como('00000000-0000-0000-0000-0000000000a3');
  v_res := public.registrar_checkin(v_id);
  if v_res->>'uso' <> 'vigencia' then raise exception 'Check-in FALLÓ: %', v_res; end if;

  reset role;
  raise notice 'Caso flujo OK: alta → cobro % ($450 con inscripción en 0) → edición a semana ($%) → check-in', v_folio, p.monto_total;
end $$;

rollback;
