-- SEC-03: public.mi_rol() devuelve el rol del usuario en sesión
-- ('admin' | 'recepcion' | 'coach') o null si su cuenta de Auth no tiene fila
-- en public.usuarios.
--
-- Por qué SECURITY DEFINER:
--   La función corre con los permisos de su dueño (postgres), así lee
--   public.usuarios sin pasar por su RLS. Si fuera SECURITY INVOKER:
--   - las políticas de SEC-04/05 que llamen a mi_rol() sobre la propia tabla
--     usuarios entrarían en recursión infinita, y
--   - el resultado dependería de que cada rol tenga SELECT sobre usuarios.
--   Es seguro porque solo devuelve el rol del propio auth.uid(): no permite
--   consultar datos de otros usuarios.
--
-- search_path vacío + nombres totalmente calificados (public., auth.) evitan
-- que alguien suplante public.usuarios o auth.uid() con objetos en otro esquema.

create or replace function public.mi_rol()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select u.rol
  from public.usuarios u
  where u.id = auth.uid();
$$;

-- Supabase concede EXECUTE a anon por default privileges en public:
-- se revoca explícitamente y solo authenticated puede ejecutarla.
revoke execute on function public.mi_rol() from public, anon;
grant execute on function public.mi_rol() to authenticated;
