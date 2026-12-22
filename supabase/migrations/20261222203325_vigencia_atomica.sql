-- SEC-09: crear_pago_htc_v2 actualiza la vigencia del alumno en la MISMA
-- transacción que el pago. Si algo falla, no queda ni pago ni vigencia.
-- Corrige en BD los bugs B1, B2 y B3 de docs/AUDITORIA.md (el front los sigue
-- teniendo con la v1 hasta SEC-10).
--
-- Regla (la de la v1 sin el bug de UTC):
--   hoy   = fecha actual en America/Mexico_City (public.hoy_negocio)
--   hasta = greatest(hoy, fecha_vigencia_hasta actual) + planes.dias
-- fecha_vigencia_hasta es el último día con acceso (incluido): «vence hoy»
-- sigue activo, así que renovar ese día suma desde la vigencia actual.
--
-- - Plan con días: fecha_vigencia_hasta y tipo_plan_actual. clase_disponible
--   NO se toca (una clase pagada y no usada no se pierde).
-- - Plan sin días (clase suelta): solo clase_disponible = true; no toca la
--   vigencia ni el plan actual. Si ya tiene una clase disponible, se rechaza.
-- - metodo_pago sigue fijo en 'efectivo' (pendiente para SEC-10).
-- - PENDIENTE (SEC-22): el CHECK de alumnos.tipo_plan_actual incluye NULL en
--   la lista y por eso acepta cualquier texto; se reemplaza por una llave
--   foránea a public.planes(codigo).

-- ==========================================
-- Fecha de negocio
-- ==========================================
-- Única fuente de «hoy». El parámetro permite probarla con un instante fijo.
create function public.hoy_negocio(p_momento timestamptz default pg_catalog.now())
returns date
language sql
stable
set search_path = ''
as $$
  select (p_momento at time zone 'America/Mexico_City')::date;
$$;

-- Solo la usa la RPC (security definer, corre como su dueño).
revoke execute on function public.hoy_negocio(timestamptz) from public, anon, authenticated;

-- ==========================================
-- RPC de cobro v2
-- ==========================================
-- security definer + search_path vacío + nombres calificados, igual que mi_rol().
create or replace function public.crear_pago_htc_v2(
  p_alumno_id uuid,
  p_plan text,
  p_incluir_inscripcion boolean
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_usuario      uuid := auth.uid();
  v_rol          text;
  v_alumno       public.alumnos%rowtype;
  v_plan         public.planes%rowtype;
  v_inscripcion  public.planes%rowtype;
  v_conceptos    jsonb := '[]'::jsonb;
  v_total        numeric(10,2) := 0;
  v_numero       bigint;
  v_folio        text;
  v_hoy          date;
begin
  -- 1) Sesión
  if v_usuario is null then
    raise exception 'Sesión no válida para registrar el pago'
      using errcode = 'insufficient_privilege';
  end if;

  -- 2) Rol (antes que los datos: quien no cobra no averigua qué existe).
  --    mi_rol() null = cuenta sin fila en usuarios.
  v_rol := public.mi_rol();
  if v_rol is null or v_rol not in ('admin', 'recepcion') then
    raise exception 'Tu rol no permite cobrar'
      using errcode = 'insufficient_privilege';
  end if;

  -- 3) Parámetros
  if p_alumno_id is null or p_plan is null or p_incluir_inscripcion is null then
    raise exception 'Faltan datos: alumno, plan e inscripción son obligatorios'
      using errcode = 'null_value_not_allowed';
  end if;

  -- 4) Alumno. for update: no lo pueden dar de baja a mitad del cobro, y dos
  --    cobros simultáneos no leen la misma vigencia (no se pierden días).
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

  -- 5) Plan. tipo = 'plan' impide cobrar 'inscripcion' como plan.
  select p.* into v_plan
  from public.planes p
  where p.codigo = p_plan and p.tipo = 'plan';

  if not found then
    raise exception 'El plan no existe' using errcode = 'no_data_found';
  end if;
  if not v_plan.activo then
    raise exception 'El plan está inactivo'
      using errcode = 'invalid_parameter_value';
  end if;

  -- Clase suelta (plan sin días): solo se guarda una clase a la vez.
  if v_plan.dias is null and coalesce(v_alumno.clase_disponible, false) then
    raise exception 'El alumno ya tiene una clase disponible'
      using errcode = 'invalid_parameter_value';
  end if;

  -- 6) Inscripción, si se pide
  if p_incluir_inscripcion then
    select p.* into v_inscripcion
    from public.planes p
    where p.codigo = 'inscripcion' and p.tipo = 'inscripcion';

    if not found or not v_inscripcion.activo then
      raise exception 'La inscripción no está disponible'
        using errcode = 'invalid_parameter_value';
    end if;

    -- Mismo formato de conceptos que la v1: el front lo lee al editar.
    v_conceptos := v_conceptos || pg_catalog.jsonb_build_object(
      'concepto', 'Inscripción', 'monto', v_inscripcion.precio);
    v_total := v_total + v_inscripcion.precio;
  end if;

  v_conceptos := v_conceptos || pg_catalog.jsonb_build_object(
    'concepto', v_plan.codigo, 'monto', v_plan.precio);
  v_total := v_total + v_plan.precio;

  -- Folio: misma secuencia que la v1, después de validar para que un rechazo
  -- no gaste números. Mínimo 5 dígitos, sin recortar (lpad a 5 recortaría a
  -- partir de 100000 y repetiría folios).
  v_numero := pg_catalog.nextval('public.pagos_folio_seq');
  v_folio := 'HTC-' || pg_catalog.lpad(
    v_numero::text, greatest(5, pg_catalog.length(v_numero::text)), '0');

  insert into public.pagos (
    folio, alumno_id, conceptos, monto_total, metodo_pago, registrado_por
  ) values (
    v_folio, p_alumno_id, v_conceptos, v_total, 'efectivo', v_usuario
  );

  -- 7) Vigencia, en la misma transacción que el pago.
  if v_plan.dias is null then
    update public.alumnos
    set clase_disponible = true
    where id = p_alumno_id;
  else
    v_hoy := public.hoy_negocio();
    -- greatest ignora null: sin vigencia cuenta desde hoy.
    update public.alumnos
    set fecha_vigencia_hasta = greatest(v_hoy, v_alumno.fecha_vigencia_hasta) + v_plan.dias,
        tipo_plan_actual = v_plan.codigo
    where id = p_alumno_id;
  end if;

  return v_folio;
end;
$$;

revoke execute on function public.crear_pago_htc_v2(uuid, text, boolean) from public, anon;
grant execute on function public.crear_pago_htc_v2(uuid, text, boolean) to authenticated;
