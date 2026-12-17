-- SEC-07: tabla public.planes con precio y días por plan + inscripción
-- (matriz en docs/permisos.md, fila 14).
--
-- - Fuente única de precios y vigencias. La RPC de cobro v2 (SEC-08/09) los
--   leerá de aquí; el front deja de tener precios propios en SEC-10.
-- - Los datos iniciales son los precios y días que hoy usa el front
--   (js/pagos.js, alumnos.html, js/utils.js calcularNuevaVigencia).
-- - Staff lee; solo admin crea y cambia. Sin DELETE: un plan se retira con
--   activo = false.
-- - actualizado_en / actualizado_por los pone un trigger con auth.uid(), nunca
--   el cliente.

-- ==========================================
-- Tabla
-- ==========================================
create table public.planes (
  codigo          text primary key,
  nombre          text not null,
  tipo            text not null check (tipo in ('plan', 'inscripcion')),
  precio          numeric(10,2) not null check (precio >= 0),
  -- null = clase suelta (no da vigencia) o inscripción
  dias            int null check (dias > 0),
  activo          boolean not null default true,
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid null references public.usuarios(id),
  -- Una inscripción nunca da días de vigencia.
  constraint planes_inscripcion_sin_dias check (tipo = 'plan' or dias is null)
);

-- ==========================================
-- Datos iniciales (como postgres: actualizado_por queda null)
-- ==========================================
insert into public.planes (codigo, nombre, tipo, precio, dias) values
  ('inscripcion', 'Inscripción',   'inscripcion', 150, null),
  ('clase',       'Clase suelta',  'plan',         50, null),
  ('semana',      'Semana',        'plan',        150,    7),
  ('mensual',     'Mensualidad',   'plan',        450,   30),
  ('combo',       'Combo mensual', 'plan',        500,   30);

-- ==========================================
-- Trigger: quién y cuándo cambió
-- ==========================================
-- En INSERT y UPDATE se sobrescriben actualizado_en y actualizado_por, así el
-- cliente no puede registrar el cambio a nombre de otro.
-- Ejecutado como postgres (consola, migraciones) auth.uid() es null, y
-- actualizado_por queda null: no hubo usuario de la app.
-- security definer + search_path vacío + nombres calificados, igual que mi_rol().
create or replace function public.planes_registrar_cambio()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.actualizado_en := pg_catalog.now();
  new.actualizado_por := auth.uid();
  return new;
end;
$$;

-- Es función de trigger: nadie necesita llamarla directo.
revoke execute on function public.planes_registrar_cambio() from public, anon, authenticated;

create trigger planes_registrar_cambio
before insert or update on public.planes
for each row
execute function public.planes_registrar_cambio();

-- ==========================================
-- RLS
-- ==========================================
-- Una cuenta sin fila en public.usuarios tiene mi_rol() = null: no ve ni
-- escribe nada. anon no tiene políticas: no ve nada.
alter table public.planes enable row level security;

-- Los tres roles leen planes (precios en cobro, vigencias en check-in).
create policy "planes_select_staff"
on public.planes for select
to authenticated
using ((select public.mi_rol()) in ('admin', 'recepcion', 'coach'));

-- Fila 14: solo admin crea planes y cambia precios.
create policy "planes_insert_admin"
on public.planes for insert
to authenticated
with check ((select public.mi_rol()) = 'admin');

create policy "planes_update_admin"
on public.planes for update
to authenticated
using ((select public.mi_rol()) = 'admin')
with check ((select public.mi_rol()) = 'admin');

-- Sin política DELETE: nadie borra planes; se retiran con activo = false.
