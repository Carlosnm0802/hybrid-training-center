-- SEC-20: quitar el acceso a una persona del personal sin perder el historial.
--
-- Problema:
-- - usuarios.id -> auth.users(id) es ON DELETE CASCADE, y pagos.registrado_por,
--   checkins.registrado_por, pagos_ediciones.editado_por y
--   planes.actualizado_por apuntan a usuarios(id) sin ON DELETE (NO ACTION).
--   Borrar en Auth a alguien con historial falla; a alguien sin historial le
--   borra su fila de usuarios.
-- - Bloquear la cuenta en Auth (banned_until) impide volver a iniciar sesión,
--   pero el JWT ya emitido sigue sirviendo hasta que expira (jwt_expiry).
--
-- Solución:
-- 1) usuarios.activo. La fila nunca se borra: quién cobró, registró o editó
--    sigue apuntando a ella.
-- 2) mi_rol() devuelve null si activo = false. Todas las políticas RLS y las
--    RPC pasan por mi_rol(): un usuario inactivo queda como «sin rol» en la
--    siguiente consulta, aunque su JWT siga vigente.
-- 3) Nadie se cambia su propio rol ni se desactiva (evita quedarse sin admin).
--    Otro admin, o postgres desde el SQL Editor, sí puede.
--
-- Solo el admin cambia activo y rol: política usuarios_update_admin (SEC-05) y
-- GRANT UPDATE a nivel tabla (SEC-21), que incluye la columna nueva.
-- Procedimiento completo en docs/operacion.md.

-- ==========================================
-- 1) usuarios.activo
-- ==========================================
-- Las filas existentes quedan activas por el default.
alter table public.usuarios
  add column activo boolean not null default true;

-- ==========================================
-- 2) mi_rol() respeta activo
-- ==========================================
-- Mismos atributos que en SEC-03 (20261216235030_mi_rol.sql). create or replace
-- conserva los GRANT/REVOKE de la función.
create or replace function public.mi_rol()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select u.rol
  from public.usuarios u
  where u.id = auth.uid()
    and u.activo;
$$;

-- ==========================================
-- 3) Nadie se cambia su propio rol ni se desactiva
-- ==========================================
-- auth.uid() null = postgres (SQL Editor, migraciones) o service_role: se permite.
-- Un usuario que no es admin no llega aquí: RLS filtra su UPDATE (0 filas).
-- security definer + search_path vacío + nombres calificados, igual que mi_rol().
create or replace function public.usuarios_proteger_propio()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null
     and old.id = auth.uid()
     and (new.rol is distinct from old.rol or new.activo is distinct from old.activo) then
    raise exception 'No puedes cambiar tu propio rol ni desactivarte'
      using errcode = 'insufficient_privilege';
  end if;

  return new;
end;
$$;

-- Es función de trigger: nadie necesita llamarla directo.
revoke execute on function public.usuarios_proteger_propio() from public, anon, authenticated;

create trigger usuarios_proteger_propio
before update of rol, activo on public.usuarios
for each row
execute function public.usuarios_proteger_propio();
