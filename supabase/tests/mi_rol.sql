-- SEC-03: prueba de public.mi_rol()
-- Ejecutar contra la BD local (nunca contra producción):
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/mi_rol.sql
-- Todo corre dentro de una transacción con rollback: no deja datos.

begin;

-- Datos de prueba (como postgres)
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin.prueba@example.com'),
  ('00000000-0000-0000-0000-0000000000b2', 'sinrol.prueba@example.com');

insert into public.usuarios (id, nombre, rol) values
  ('00000000-0000-0000-0000-0000000000a1', 'Admin de prueba', 'admin');

-- a) usuario autenticado con rol admin → 'admin'
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

do $$
declare r text := public.mi_rol();
begin
  if r is distinct from 'admin' then
    raise exception 'Caso a FALLÓ: se esperaba admin y llegó %', coalesce(r, 'null');
  end if;
  raise notice 'Caso a OK: admin → %', r;
end $$;

-- b) usuario autenticado sin fila en usuarios → null
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';

do $$
declare r text := public.mi_rol();
begin
  if r is not null then
    raise exception 'Caso b FALLÓ: se esperaba null y llegó %', r;
  end if;
  raise notice 'Caso b OK: sin fila en usuarios → null';
end $$;

-- c) rol anon → no puede ejecutar la función
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

do $$
begin
  perform public.mi_rol();
  raise exception 'Caso c FALLÓ: anon pudo ejecutar mi_rol()';
exception
  when insufficient_privilege then
    raise notice 'Caso c OK: anon no puede ejecutar mi_rol() (%)', sqlerrm;
end $$;

rollback;
