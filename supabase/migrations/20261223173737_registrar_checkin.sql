-- SEC-16: RPC registrar_checkin (matriz en docs/permisos.md, fila 7).
--
-- El check-in y el consumo de la clase suelta ocurren en una sola transacción,
-- con la fecha de negocio de México (public.hoy_negocio). Reglas:
-- - Alumno dado de baja (activo = false): siempre se rechaza.
-- - Vigencia activa (fecha_vigencia_hasta >= hoy; «vence hoy» entra): check-in;
--   clase_disponible no se toca.
-- - Sin vigencia y con clase_disponible: check-in y clase_disponible = false.
-- - Sin las dos: se rechaza, salvo p_forzar = true por admin o recepcion
--   (decisión del dueño, 2026-12-23): check-in con alerta_mostrada = true, sin
--   tocar clase ni vigencia. El coach no puede forzar. Con vigencia o clase,
--   p_forzar se ignora.
-- - Dos check-ins el mismo día se permiten (decisión del dueño).
-- - registrado_por = auth.uid(); nunca viene del navegador.
--
-- Nota: SEC-04 (20261217000130_rls_alumnos_checkins.sql) dejó la política
-- checkins_insert_staff_propio como temporal hasta SEC-16, y SEC-21
-- (20261221220201_grants_data_api.sql) dio GRANT INSERT en checkins a
-- authenticated. Las dos se quitan aquí; esas migraciones no se editan.
-- Desde ahora los check-ins solo entran por esta RPC.

-- security definer + search_path vacío + nombres calificados, igual que mi_rol().
create function public.registrar_checkin(
  p_alumno_id uuid,
  p_forzar boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_usuario uuid := auth.uid();
  v_rol     text;
  v_forzar  boolean := coalesce(p_forzar, false);
  v_alumno  public.alumnos%rowtype;
  v_hoy     date;
  v_uso     text;
  v_alerta  boolean := false;
  v_id      uuid;
begin
  -- 1) Sesión
  if v_usuario is null then
    raise exception 'Sesión no válida para registrar el check-in'
      using errcode = 'insufficient_privilege';
  end if;

  -- 2) Rol. mi_rol() null = cuenta sin fila en usuarios.
  v_rol := public.mi_rol();
  if v_rol is null or v_rol not in ('admin', 'recepcion', 'coach') then
    raise exception 'Tu rol no permite registrar check-ins'
      using errcode = 'insufficient_privilege';
  end if;

  -- 3) Parámetros
  if p_alumno_id is null then
    raise exception 'Falta el alumno' using errcode = 'null_value_not_allowed';
  end if;

  -- 4) Alumno. for update: dos check-ins simultáneos no gastan la misma clase.
  select a.* into v_alumno
  from public.alumnos a
  where a.id = p_alumno_id
  for update;

  if not found then
    raise exception 'El alumno no existe' using errcode = 'no_data_found';
  end if;
  if not v_alumno.activo then
    raise exception 'El alumno está dado de baja'
      using errcode = 'invalid_parameter_value';
  end if;

  -- 5) Fecha de negocio (México)
  v_hoy := public.hoy_negocio();

  -- 6) Decisión
  if v_alumno.fecha_vigencia_hasta is not null and v_alumno.fecha_vigencia_hasta >= v_hoy then
    v_uso := 'vigencia';
  elsif coalesce(v_alumno.clase_disponible, false) then
    v_uso := 'clase';
    update public.alumnos
    set clase_disponible = false
    where id = v_alumno.id;
  elsif v_forzar then
    if v_rol not in ('admin', 'recepcion') then
      raise exception 'Tu rol no permite dar acceso sin pago'
        using errcode = 'insufficient_privilege';
    end if;
    v_uso := 'sin_pago';
    v_alerta := true;
  else
    raise exception '% no tiene vigencia activa ni clase disponible: requiere pago',
      v_alumno.nombre_completo
      using errcode = 'P0001';
  end if;

  -- 7) Check-in a nombre de quien tiene la sesión
  insert into public.checkins (alumno_id, registrado_por, alerta_mostrada)
  values (v_alumno.id, v_usuario, v_alerta)
  returning id into v_id;

  return pg_catalog.jsonb_build_object(
    'checkin_id', v_id,
    'uso', v_uso,
    'fecha_vigencia_hasta', v_alumno.fecha_vigencia_hasta,
    'alerta_mostrada', v_alerta
  );
end;
$$;

revoke execute on function public.registrar_checkin(uuid, boolean) from public, anon;
grant execute on function public.registrar_checkin(uuid, boolean) to authenticated;

-- ==========================================
-- Cerrar el INSERT directo en checkins
-- ==========================================
drop policy "checkins_insert_staff_propio" on public.checkins;
revoke insert on public.checkins from authenticated;
