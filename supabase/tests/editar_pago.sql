-- SEC-11: pruebas de public.editar_pago_htc y public.pagos_ediciones
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/editar_pago.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
-- Los cobros los hace recepcion con crear_pago_htc_v2 (traen la foto de
-- vigencia); las ediciones, admin. Las filas se verifican como postgres.
-- Todos los pagos tienen el mismo now() de la transacción: el «último» lo
-- decide el folio, igual que el desempate de la RPC.
-- Cada caso imprime: caso | esperado | obtenido.
-- No depende de los datos que ya haya en la BD (SEC-19): la bitácora se
-- cuenta solo sobre los pagos que crea la prueba.

begin;

-- ==========================================
-- Datos de prueba
-- ==========================================
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000e1', 'admin.edicion@example.com'),
  ('00000000-0000-0000-0000-0000000000e2', 'recepcion.edicion@example.com'),
  ('00000000-0000-0000-0000-0000000000e3', 'coach.edicion@example.com'),
  ('00000000-0000-0000-0000-0000000000e4', 'sinrol.edicion@example.com');
insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000e1', 'Admin edición', 'admin'),
  ('00000000-0000-0000-0000-0000000000e2', 'Recepción edición', 'recepcion'),
  ('00000000-0000-0000-0000-0000000000e3', 'Coach edición', 'coach');

create temp table ref on commit drop as
  select public.hoy_negocio() as hoy;

-- Alumno gNN con vigencia previa hoy + desfase (null = sin vigencia).
insert into public.alumnos
  (id, nombre_completo, telefono, email, modalidad, fecha_vigencia_hasta, tipo_plan_actual)
select ('00000000-0000-0000-0000-0000000001' || v.n)::uuid, 'Alumno ' || v.n, '5512345678',
       'g' || v.n || '@example.com', 'boxeo', r.hoy + v.desfase, v.plan
from ref r, (values
  ('01', null::int, null), ('02', 10, 'mensual'), ('03', null, null), ('04', 5, 'semana'),
  ('05', null, null), ('06', null, null), ('07', null, null), ('08', null, null),
  ('09', null, null), ('10', null, null), ('11', null, null), ('12', null, null)
) as v(n, desfase, plan);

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

create function pg_temp.alumno(p_n text) returns uuid language sql as $$
  select ('00000000-0000-0000-0000-0000000001' || p_n)::uuid;
$$;

create function pg_temp.pago(p_folio text) returns uuid language sql as $$
  select id from public.pagos where folio = p_folio;
$$;

-- Cobro como recepcion; devuelve el folio.
create function pg_temp.cobrar(p_n text, p_plan text, p_insc boolean) returns text
language plpgsql as $$
declare v_folio text;
begin
  perform pg_temp.como('00000000-0000-0000-0000-0000000000e2');
  v_folio := public.crear_pago_htc_v2(pg_temp.alumno(p_n), p_plan, p_insc);
  reset role;
  return v_folio;
end;
$$;

-- Edición como admin que debe aceptarse.
create function pg_temp.editar_ok(
  p_caso text, p_folio text, p_plan text, p_insc boolean, p_motivo text,
  p_hasta date, p_tipo text, p_clase boolean, p_monto numeric
) returns void language plpgsql as $$
declare
  v_antes public.pagos%rowtype;
  p public.pagos%rowtype;
  a public.alumnos%rowtype;
  v_bitacora_antes int;
  v_bitacora_despues int;
begin
  select * into v_antes from public.pagos where folio = p_folio;
  select count(*) into v_bitacora_antes from public.pagos_ediciones where pago_id = v_antes.id;

  perform pg_temp.como('00000000-0000-0000-0000-0000000000e1');
  perform public.editar_pago_htc(v_antes.id, p_plan, p_insc, p_motivo);
  reset role;

  select * into p from public.pagos where folio = p_folio;
  select * into a from public.alumnos where id = p.alumno_id;
  select count(*) into v_bitacora_despues from public.pagos_ediciones where pago_id = p.id;

  raise notice 'TABLA | % | % (%, clase %), monto % | % (%, clase %), monto %, bitácora +%',
    p_caso, p_hasta, p_tipo, p_clase, p_monto,
    a.fecha_vigencia_hasta, a.tipo_plan_actual, a.clase_disponible, p.monto_total,
    v_bitacora_despues - v_bitacora_antes;

  if a.fecha_vigencia_hasta is distinct from p_hasta
     or a.tipo_plan_actual is distinct from p_tipo
     or a.clase_disponible is distinct from p_clase
     or p.monto_total is distinct from p_monto
     or v_bitacora_despues <> v_bitacora_antes + 1
     or not p.editado
     -- se conservan folio, fecha, alumno, método y quién cobró
     or p.fecha_pago is distinct from v_antes.fecha_pago
     or p.alumno_id is distinct from v_antes.alumno_id
     or p.metodo_pago is distinct from v_antes.metodo_pago
     or p.registrado_por is distinct from v_antes.registrado_por then
    raise exception '% FALLÓ', p_caso;
  end if;
end;
$$;

-- Edición que debe rechazarse sin dejar rastro (pago, alumno ni bitácora).
create function pg_temp.editar_rechazo(
  p_caso text, p_usuario text, p_folio text, p_plan text, p_insc boolean, p_motivo text,
  p_estado text, p_mensaje text
) returns void language plpgsql as $$
declare
  v_pago_id uuid := pg_temp.pago(p_folio);
  v_antes jsonb;
  v_despues jsonb;
begin
  select pg_catalog.jsonb_build_object(
    'pago', (select to_jsonb(p) from public.pagos p where p.id = v_pago_id),
    'alumno', (select to_jsonb(a) from public.alumnos a join public.pagos p on p.alumno_id = a.id where p.id = v_pago_id),
    'bitacora', (select count(*) from public.pagos_ediciones))
  into v_antes;

  perform pg_temp.como(p_usuario);
  begin
    perform public.editar_pago_htc(v_pago_id, p_plan, p_insc, p_motivo);
    raise exception '% FALLÓ: la edición se aceptó', p_caso using errcode = 'P0004';
  exception
    when assert_failure then raise;
    when others then
      if sqlstate <> p_estado or sqlerrm not like p_mensaje then
        raise exception '% FALLÓ: error inesperado [%] %', p_caso, sqlstate, sqlerrm;
      end if;
      raise notice 'TABLA | % | rechazo [%] % | [%] %', p_caso, p_estado, p_mensaje, sqlstate, sqlerrm;
  end;
  reset role;

  select pg_catalog.jsonb_build_object(
    'pago', (select to_jsonb(p) from public.pagos p where p.id = v_pago_id),
    'alumno', (select to_jsonb(a) from public.alumnos a join public.pagos p on p.alumno_id = a.id where p.id = v_pago_id),
    'bitacora', (select count(*) from public.pagos_ediciones))
  into v_despues;

  if v_antes is distinct from v_despues then
    raise exception '% FALLÓ: el rechazo cambió algo', p_caso;
  end if;
end;
$$;

-- Folios de cada alumno
create temp table f (n text primary key, folio text) on commit drop;

-- ==========================================
-- Transiciones de vigencia
-- ==========================================
-- 1) días → días, alumno sin vigencia: mensual (H+30) → semana
insert into f values ('01', pg_temp.cobrar('01', 'mensual', false));
select pg_temp.editar_ok('1 mensual → semana, sin vigencia previa',
  (select folio from f where n = '01'), 'semana', false, '  Cobré mal el plan  ',
  hoy + 7, 'semana', false, 150) from ref;

-- 2) días → días con renovación anticipada: previa H+10, mensual → H+40; a semana → H+17
insert into f values ('02', pg_temp.cobrar('02', 'mensual', false));
select pg_temp.editar_ok('2 mensual → semana, previa H+10 (conserva los 10)',
  (select folio from f where n = '02'), 'semana', false, 'Era semana, no mes',
  hoy + 17, 'semana', false, 150) from ref;

-- 3) planes.dias cambió después del cobro: se restan los 30 que dio el pago, no 45
insert into f values ('03', pg_temp.cobrar('03', 'mensual', false));
update public.planes set dias = 45 where codigo = 'mensual';
select pg_temp.editar_ok('3 mensual (cobrado con 30, hoy 45) → semana',
  (select folio from f where n = '03'), 'semana', false, 'Era semana, no mes',
  hoy + 7, 'semana', false, 150) from ref;
update public.planes set dias = 30 where codigo = 'mensual';

-- 4) días → clase: previa H+5 semana; mensual → H+35; a clase vuelve a H+5 semana
insert into f values ('04', pg_temp.cobrar('04', 'mensual', false));
select pg_temp.editar_ok('4 mensual → clase, previa H+5 semana',
  (select folio from f where n = '04'), 'clase', false, 'Solo vino a una clase',
  hoy + 5, 'semana', true, 50) from ref;
-- 4b) se puede volver a editar (la foto se reescribió): clase → mensual = H+5+30
select pg_temp.editar_ok('4b re-edición clase → mensual, previa H+5',
  (select folio from f where n = '04'), 'mensual', false, 'Al final sí era mensual',
  hoy + 35, 'mensual', false, 450) from ref;

-- 5) clase → días, clase sin usar
insert into f values ('05', pg_temp.cobrar('05', 'clase', false));
select pg_temp.editar_ok('5 clase sin usar → mensual',
  (select folio from f where n = '05'), 'mensual', false, 'Se quedó con el mes',
  hoy + 30, 'mensual', false, 450) from ref;

-- 6) clase → días con la clase ya usada en un check-in
insert into f values ('06', pg_temp.cobrar('06', 'clase', false));
update public.alumnos set clase_disponible = false where id = pg_temp.alumno('06');
select pg_temp.editar_rechazo('6 clase ya usada → mensual', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '06'), 'mensual', false, 'Se quedó con el mes',
  '22023', 'La clase de este pago ya se usó%');

-- 7) mismo plan, solo se quita la inscripción: la vigencia no cambia
insert into f values ('07', pg_temp.cobrar('07', 'mensual', true));
select pg_temp.editar_ok('7 quitar inscripción (mismo plan)',
  (select folio from f where n = '07'), 'mensual', false, 'Ya estaba inscrito',
  hoy + 30, 'mensual', false, 450) from ref;

-- 7b) ajuste: el concepto que no cambia conserva su monto. El mensual sube a 500
--     después del cobro; al quitar la inscripción el mensual sigue en 450.
insert into f values ('08', pg_temp.cobrar('08', 'mensual', true));
update public.planes set precio = 500 where codigo = 'mensual';
update public.planes set precio = 175 where codigo = 'inscripcion';
select pg_temp.editar_ok('7b precio del mensual cambió; quitar inscripción → mensual conserva 450',
  (select folio from f where n = '08'), 'mensual', false, 'Ya estaba inscrito',
  hoy + 30, 'mensual', false, 450) from ref;
--     y al volver a agregarla, la inscripción (concepto nuevo) toma el precio actual
select pg_temp.editar_ok('7c volver a agregar inscripción → 450 + 175 actual',
  (select folio from f where n = '08'), 'mensual', true, 'Sí faltaba la inscripción',
  hoy + 30, 'mensual', false, 625) from ref;
--     y un plan nuevo también toma el precio actual
select pg_temp.editar_ok('7d mensual → combo (precio actual 500) con inscripción conservada 175',
  (select folio from f where n = '08'), 'combo', true, 'Era combo, no mensual',
  hoy + 30, 'combo', false, 675) from ref;
update public.planes set precio = 450 where codigo = 'mensual';
update public.planes set precio = 150 where codigo = 'inscripcion';

-- ==========================================
-- Rechazos
-- ==========================================
-- 8) y 9) alumno con dos pagos
insert into f values ('09', pg_temp.cobrar('09', 'semana', false));
insert into f values ('09b', pg_temp.cobrar('09', 'mensual', false));
select pg_temp.editar_rechazo('8 inscripción en un pago que no es el primero', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '09b'), 'mensual', true, 'Faltó la inscripción',
  '22023', 'La inscripción solo puede ir en el primer pago%');
select pg_temp.editar_rechazo('9 editar un pago que no es el último', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '09'), 'mensual', false, 'Corrijo el primero',
  '22023', 'Solo se puede editar el último pago%');

-- 10) motivo
select pg_temp.editar_rechazo('10a motivo vacío', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'mensual', false, '', '22023', 'El motivo es obligatorio%');
select pg_temp.editar_rechazo('10b motivo solo espacios', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'mensual', false, E'   \t\n  ', '22023', 'El motivo es obligatorio%');
select pg_temp.editar_rechazo('10c motivo de 3 letras', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'mensual', false, 'abc', '22023', 'El motivo es obligatorio%');
select pg_temp.editar_rechazo('10d motivo null', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'mensual', false, null, '22004', 'Faltan datos%');

-- 11) roles
select pg_temp.editar_rechazo('11a recepcion', '00000000-0000-0000-0000-0000000000e2',
  (select folio from f where n = '01'), 'mensual', false, 'Corrección válida', '42501', 'Tu rol no permite editar pagos');
select pg_temp.editar_rechazo('11b coach', '00000000-0000-0000-0000-0000000000e3',
  (select folio from f where n = '01'), 'mensual', false, 'Corrección válida', '42501', 'Tu rol no permite editar pagos');
select pg_temp.editar_rechazo('11c sin fila en usuarios', '00000000-0000-0000-0000-0000000000e4',
  (select folio from f where n = '01'), 'mensual', false, 'Corrección válida', '42501', 'Tu rol no permite editar pagos');
select pg_temp.editar_rechazo('11d sin auth.uid()', '',
  (select folio from f where n = '01'), 'mensual', false, 'Corrección válida', '42501', 'Sesión no válida');
select pg_temp.editar_rechazo('11e anon', null,
  (select folio from f where n = '01'), 'mensual', false, 'Corrección válida', '42501', 'permission denied for function editar_pago_htc');

-- 12) la vigencia cambió por fuera después del pago
insert into f values ('10', pg_temp.cobrar('10', 'mensual', false));
update public.alumnos set fecha_vigencia_hasta = fecha_vigencia_hasta + 3 where id = pg_temp.alumno('10');
select pg_temp.editar_rechazo('12 vigencia cambiada por fuera', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '10'), 'semana', false, 'Era semana, no mes',
  '22023', 'La vigencia del alumno cambió después de este pago%');

-- 13) pago viejo (v1, sin foto): no se cambia el plan; sí la inscripción
insert into public.pagos (folio, alumno_id, conceptos, monto_total, metodo_pago, registrado_por)
values ('HTC-V1-PRUEBA', pg_temp.alumno('11'),
  '[{"concepto":"Inscripción","monto":150},{"concepto":"mensualidad","monto":450}]',
  600, 'efectivo', '00000000-0000-0000-0000-0000000000e2');
update public.alumnos set fecha_vigencia_hasta = (select hoy + 30 from ref), tipo_plan_actual = 'mensual'
where id = pg_temp.alumno('11');
select pg_temp.editar_rechazo('13a pago v1: cambiar plan', '00000000-0000-0000-0000-0000000000e1',
  'HTC-V1-PRUEBA', 'semana', true, 'Era semana, no mes',
  '22023', 'Este pago es anterior al registro de vigencia%');
select pg_temp.editar_ok('13b pago v1: quitar solo la inscripción',
  'HTC-V1-PRUEBA', 'mensual', false, 'Ya estaba inscrito',
  hoy + 30, 'mensual', false, 450) from ref;

-- 14) sin cambios
select pg_temp.editar_rechazo('14 el pago no cambia', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'semana', false, 'Sin cambios reales',
  '22023', 'El pago no cambia');

-- extra) días → clase cuando el alumno ya tiene una clase disponible
insert into f values ('12a', pg_temp.cobrar('12', 'clase', false));
insert into f values ('12b', pg_temp.cobrar('12', 'mensual', false));
select pg_temp.editar_rechazo('15 mensual → clase con clase ya disponible', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '12b'), 'clase', false, 'Era clase suelta',
  '22023', 'El alumno ya tiene una clase disponible');

-- extra) plan inexistente y plan inactivo
update public.planes set activo = false where codigo = 'combo';
select pg_temp.editar_rechazo('16a plan inactivo', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'combo', false, 'Era combo, no semana',
  '22023', 'El plan está inactivo');
update public.planes set activo = true where codigo = 'combo';
select pg_temp.editar_rechazo('16b plan inexistente', '00000000-0000-0000-0000-0000000000e1',
  (select folio from f where n = '01'), 'anual', false, 'Era anual, no semana',
  'P0002', 'El plan no existe');

-- ==========================================
-- 17) Bitácora
-- ==========================================
do $$
declare
  e public.pagos_ediciones%rowtype;
  v_hoy date := (select hoy from ref);
  v_n int;
  v_pagos uuid[];
begin
  select * into e from public.pagos_ediciones
  where pago_id = pg_temp.pago((select folio from f where n = '01'));

  raise notice 'TABLA | 17a bitácora del caso 1 | antes 450 / H+30 mensual → después 150 / H+7 semana; motivo recortado; admin | antes % / % % → después % / % %; motivo «%»; editado_por %',
    e.antes->>'monto_total', e.antes->'alumno'->>'fecha_vigencia_hasta', e.antes->'alumno'->>'tipo_plan_actual',
    e.despues->>'monto_total', e.despues->'alumno'->>'fecha_vigencia_hasta', e.despues->'alumno'->>'tipo_plan_actual',
    e.motivo, e.editado_por;

  if (e.antes->>'monto_total')::numeric <> 450 or (e.despues->>'monto_total')::numeric <> 150
     or (e.antes->'alumno'->>'fecha_vigencia_hasta')::date <> v_hoy + 30
     or (e.despues->'alumno'->>'fecha_vigencia_hasta')::date <> v_hoy + 7
     or e.antes->'conceptos'->0->>'concepto' <> 'mensual'
     or e.despues->'conceptos'->0->>'concepto' <> 'semana'
     or e.motivo <> 'Cobré mal el plan'
     or e.editado_por <> '00000000-0000-0000-0000-0000000000e1'
     or e.editado_en is null then
    raise exception '17a FALLÓ';
  end if;

  -- Solo el admin lee
  perform pg_temp.como('00000000-0000-0000-0000-0000000000e2');
  select count(*) into v_n from public.pagos_ediciones;
  reset role;
  raise notice 'TABLA | 17b recepcion lee la bitácora | 0 filas | % filas', v_n;
  if v_n <> 0 then raise exception '17b FALLÓ'; end if;

  perform pg_temp.como('00000000-0000-0000-0000-0000000000e3');
  select count(*) into v_n from public.pagos_ediciones;
  reset role;
  raise notice 'TABLA | 17c coach lee la bitácora | 0 filas | % filas', v_n;
  if v_n <> 0 then raise exception '17c FALLÓ'; end if;

  -- Ids de los pagos de esta prueba, como postgres (admin no lee la temp f).
  select array_agg(id) into v_pagos from public.pagos
  where folio in (select folio from f) or folio = 'HTC-V1-PRUEBA';

  perform pg_temp.como('00000000-0000-0000-0000-0000000000e1');
  select count(*) into v_n from public.pagos_ediciones pe
  where pe.pago_id = any (v_pagos);
  reset role;
  raise notice 'TABLA | 17d admin lee la bitácora de los pagos de prueba | 11 filas (ediciones OK) | % filas', v_n;
  if v_n <> 11 then raise exception '17d FALLÓ'; end if;
end $$;

-- 17e) nadie escribe la bitácora directo (ni el admin)
do $$
declare v_rol text;
begin
  foreach v_rol in array array['00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000e2'] loop
    perform pg_temp.como(v_rol);
    begin
      insert into public.pagos_ediciones (pago_id, antes, despues, motivo, editado_por)
      select id, '{}', '{}', 'insert directo', v_rol::uuid from public.pagos limit 1;
      raise exception '17e FALLÓ: insert directo aceptado' using errcode = 'P0004';
    exception
      when assert_failure then raise;
      when insufficient_privilege then null;
    end;
    begin
      update public.pagos_ediciones set motivo = 'cambiado a mano';
      raise exception '17e FALLÓ: update directo aceptado' using errcode = 'P0004';
    exception
      when assert_failure then raise;
      when insufficient_privilege then null;
    end;
    begin
      delete from public.pagos_ediciones;
      raise exception '17e FALLÓ: delete directo aceptado' using errcode = 'P0004';
    exception
      when assert_failure then raise;
      when insufficient_privilege then null;
    end;
    reset role;
  end loop;
  raise notice 'TABLA | 17e insert/update/delete directo en la bitácora (admin y recepcion) | permission denied | permission denied';
end $$;

-- 17f) anon no puede ni leerla
do $$
begin
  perform pg_temp.como(null);
  begin
    perform 1 from public.pagos_ediciones;
    raise exception '17f FALLÓ' using errcode = 'P0004';
  exception
    when assert_failure then raise;
    when insufficient_privilege then
      raise notice 'TABLA | 17f anon lee la bitácora | permission denied | %', sqlerrm;
  end;
  reset role;
end $$;

rollback;
