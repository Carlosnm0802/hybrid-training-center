-- SEC-22: pruebas de la FK alumnos.tipo_plan_actual -> planes(codigo)
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/fk_tipo_plan.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- Todo corre como postgres: se prueba la restricción, no los permisos. Para la
-- RPC solo se fija request.jwt.claims (auth.uid() y mi_rol() lo leen de ahí).

begin;

-- ==========================================
-- Datos de prueba
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a2', 'recepcion.prueba@example.com');

insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000a2', 'Recepción de prueba', 'recepcion');

insert into public.alumnos (id, nombre_completo, telefono, email, modalidad) values
  ('00000000-0000-0000-0000-0000000000c1', 'Alumno Base', '5500000001', 'c1@example.com', 'boxeo');

-- Ejecuta p_sql y exige el SQLSTATE p_estado con el constraint p_constraint.
create function pg_temp.rechaza(p_caso text, p_sql text, p_estado text, p_constraint text) returns void
language plpgsql as $$
declare v_estado text; v_constraint text;
begin
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_estado = returned_sqlstate, v_constraint = constraint_name;
    if v_estado is distinct from p_estado or v_constraint is distinct from p_constraint then
      raise exception '% FALLÓ: % % (esperado % %): %',
        p_caso, v_estado, v_constraint, p_estado, p_constraint, sqlerrm;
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
exception when others then
  raise exception '% FALLÓ: rechazado (%)', p_caso, sqlerrm;
end;
$$;

create function pg_temp.plan_de(p_codigo text) returns text language sql as $$
  select pg_catalog.format(
    'update public.alumnos set tipo_plan_actual = %L where id = ''00000000-0000-0000-0000-0000000000c1''',
    p_codigo);
$$;

-- ==========================================
-- 1) Qué acepta tipo_plan_actual
-- ==========================================
do $$
declare n int;
begin
  perform pg_temp.rechaza('valor inventado (update)', pg_temp.plan_de('platino'),
    '23503', 'alumnos_tipo_plan_actual_fkey');
  perform pg_temp.rechaza('valor inventado (insert)',
    'insert into public.alumnos (nombre_completo, telefono, email, modalidad, tipo_plan_actual) '
    'values (''Ana López'', ''5512345678'', ''ana@example.com'', ''boxeo'', ''platino'')',
    '23503', 'alumnos_tipo_plan_actual_fkey');
  perform pg_temp.rechaza('mayúsculas', pg_temp.plan_de('Mensual'),
    '23503', 'alumnos_tipo_plan_actual_fkey');
  perform pg_temp.rechaza('inscripcion', pg_temp.plan_de('inscripcion'),
    '23514', 'alumnos_tipo_plan_actual_no_inscripcion');

  perform pg_temp.acepta('null', pg_temp.plan_de(null));
  perform pg_temp.acepta('mensual', pg_temp.plan_de('mensual'));
  perform pg_temp.acepta('clase', pg_temp.plan_de('clase'));

  -- El CHECK viejo ya no está: en la columna solo queda el de inscripción.
  select count(*) into n
  from pg_catalog.pg_constraint c
  where c.contype = 'c'
    and c.conrelid = 'public.alumnos'::regclass
    and c.conkey = array[(
      select a.attnum from pg_catalog.pg_attribute a
      where a.attrelid = 'public.alumnos'::regclass and a.attname = 'tipo_plan_actual')]
    and c.conname <> 'alumnos_tipo_plan_actual_no_inscripcion';
  if n <> 0 then raise exception 'CHECK viejo FALLÓ: quedan % CHECK en la columna', n; end if;

  raise notice 'Caso valores OK: inventado e inscripcion se rechazan; null y planes existentes entran';
end $$;

-- ==========================================
-- 2) Un plan nuevo se cobra sin tocar código
-- ==========================================
insert into public.planes (codigo, nombre, tipo, precio, dias) values
  ('trimestral', 'Trimestral', 'plan', 1200, 90);

update public.alumnos set tipo_plan_actual = null, fecha_vigencia_hasta = null
where id = '00000000-0000-0000-0000-0000000000c1';

select set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}', true);

do $$
declare
  v_folio text;
  a public.alumnos%rowtype;
  p public.pagos%rowtype;
begin
  v_folio := public.crear_pago_htc_v2('00000000-0000-0000-0000-0000000000c1', 'trimestral', false);

  select * into p from public.pagos where folio = v_folio;
  select * into a from public.alumnos where id = '00000000-0000-0000-0000-0000000000c1';
  if p.monto_total <> 1200 or a.tipo_plan_actual is distinct from 'trimestral'
     or a.fecha_vigencia_hasta is distinct from public.hoy_negocio() + 90 then
    raise exception 'Cobro trimestral FALLÓ: monto % plan % vigencia %',
      p.monto_total, a.tipo_plan_actual, a.fecha_vigencia_hasta;
  end if;

  raise notice 'Caso plan nuevo OK: % cobró trimestral ($%), vigencia hasta %',
    v_folio, p.monto_total, a.fecha_vigencia_hasta;
end $$;

select set_config('request.jwt.claims', '', true);

-- ==========================================
-- 3) No se borra ni se renombra un plan en uso
-- ==========================================
insert into public.planes (codigo, nombre, tipo, precio, dias) values
  ('temporal', 'Temporal', 'plan', 100, 10);

do $$
begin
  perform pg_temp.rechaza('borrar plan en uso',
    'delete from public.planes where codigo = ''trimestral''',
    '23503', 'alumnos_tipo_plan_actual_fkey');
  perform pg_temp.rechaza('renombrar plan en uso',
    'update public.planes set codigo = ''trimestral2'' where codigo = ''trimestral''',
    '23503', 'alumnos_tipo_plan_actual_fkey');
  -- Control: un plan que nadie tiene como plan actual sí se borra.
  perform pg_temp.acepta('borrar plan sin uso',
    'delete from public.planes where codigo = ''temporal''');

  raise notice 'Caso RESTRICT OK: un plan en uso no se borra ni se renombra; uno sin uso sí se borra';
end $$;

rollback;
