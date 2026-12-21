-- SEC-07: prueba de la tabla planes (datos iniciales, RLS y trigger)
-- Ejecutar contra la BD local (nunca contra producción):
--   docker exec -i supabase_db_hybrid-training-center \
--     psql -U postgres -v ON_ERROR_STOP=1 < supabase/tests/planes.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.
--
-- Ojo: un UPDATE/DELETE filtrado por RLS no da error, solo afecta 0 filas;
-- por eso se comprueba el número de filas con GET DIAGNOSTICS.
-- DELETE da insufficient_privilege: no hay GRANT (SEC-21).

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

-- ==========================================
-- 1) Datos iniciales: 5 planes con los precios y días del front
-- ==========================================
do $$
declare n int;
begin
  select count(*) into n from public.planes;
  if n <> 5 then raise exception 'Datos iniciales FALLÓ: hay % planes (esperado 5)', n; end if;

  select count(*) into n
  from public.planes p
  join (values
    ('inscripcion', 'inscripcion', 150.00, null::int),
    ('clase',       'plan',         50.00, null),
    ('semana',      'plan',        150.00,    7),
    ('mensual',     'plan',        450.00,   30),
    ('combo',       'plan',        500.00,   30)
  ) as e(codigo, tipo, precio, dias)
    on  p.codigo = e.codigo
    and p.tipo = e.tipo
    and p.precio = e.precio
    and p.dias is not distinct from e.dias
    and p.activo;
  if n <> 5 then raise exception 'Datos iniciales FALLÓ: solo % planes coinciden en tipo/precio/días', n; end if;

  -- Una inscripción no puede tener días
  begin
    update public.planes set dias = 30 where codigo = 'inscripcion';
    raise exception 'Datos iniciales FALLÓ: inscripción aceptó días';
  exception when check_violation then null;
  end;

  raise notice 'Caso datos iniciales OK: 5 planes con precios y días correctos; inscripción sin días';
end $$;

-- ==========================================
-- 2) Sin rol: ve 0 planes
-- ==========================================
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a4","role":"authenticated"}';

do $$
declare n int;
begin
  select count(*) into n from public.planes;
  if n <> 0 then raise exception 'Sin rol FALLÓ: ve % planes', n; end if;
  raise notice 'Caso sin rol OK: ve 0 planes';
end $$;

-- ==========================================
-- 3) recepcion y coach: leen, no cambian precio (0 filas)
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

    select count(*) into n from public.planes;
    if n <> 5 then raise exception '% FALLÓ: ve % planes (esperado 5)', r.rol, n; end if;

    update public.planes set precio = 1 where codigo = 'mensual';
    get diagnostics n = row_count;
    if n <> 0 then raise exception '% FALLÓ: cambió precio en % filas', r.rol, n; end if;

    begin
      insert into public.planes (codigo, nombre, tipo, precio, dias)
      values ('pirata', 'Plan pirata', 'plan', 1, 30);
      raise exception '% FALLÓ: pudo crear un plan', r.rol;
    exception when insufficient_privilege then null;
    end;
  end loop;

  raise notice 'Caso recepcion/coach OK: leen 5 planes, no cambian precio ni crean planes';
end $$;

-- ==========================================
-- 4) admin: cambia precio; actualizado_por = su id (aunque mande otro)
-- ==========================================
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

do $$
declare
  n int;
  p record;
begin
  if public.mi_rol() is distinct from 'admin' then
    raise exception 'La sesión no es admin (mi_rol = %)', public.mi_rol();
  end if;

  -- Intenta registrar el cambio a nombre de recepcion: el trigger lo corrige.
  update public.planes
  set precio = 480,
      actualizado_por = '00000000-0000-0000-0000-0000000000a2'
  where codigo = 'mensual';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'admin FALLÓ: cambió precio en % filas (esperado 1)', n; end if;

  select precio, actualizado_por into p from public.planes where codigo = 'mensual';
  if p.precio <> 480 then raise exception 'admin FALLÓ: precio = % (esperado 480)', p.precio; end if;
  if p.actualizado_por is distinct from '00000000-0000-0000-0000-0000000000a1' then
    raise exception 'admin FALLÓ: actualizado_por = % (esperado admin)', p.actualizado_por;
  end if;

  -- Alta de plan: también queda a su nombre
  insert into public.planes (codigo, nombre, tipo, precio, dias, actualizado_por)
  values ('quincena', 'Quincena', 'plan', 250, 15, '00000000-0000-0000-0000-0000000000a2');

  select actualizado_por into p from public.planes where codigo = 'quincena';
  if p.actualizado_por is distinct from '00000000-0000-0000-0000-0000000000a1' then
    raise exception 'admin FALLÓ: alta con actualizado_por = % (esperado admin)', p.actualizado_por;
  end if;

  -- Precio negativo: error
  begin
    update public.planes set precio = -10 where codigo = 'clase';
    raise exception 'admin FALLÓ: aceptó precio negativo';
  exception when check_violation then null;
  end;

  raise notice 'Caso admin OK: cambia precio y crea plan a su nombre; precio negativo da error';
end $$;

-- ==========================================
-- 5) Nadie borra planes (admin, recepcion, coach)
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
      delete from public.planes;
      raise exception '% FALLÓ: tiene DELETE en planes', r.rol;
    exception when insufficient_privilege then null;
    end;
  end loop;

  raise notice 'Caso DELETE OK: admin, recepcion y coach no pueden borrar planes';
end $$;

rollback;
