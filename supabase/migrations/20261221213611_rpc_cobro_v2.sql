-- SEC-08: RPC de cobro v2. Monto, folio y usuario se calculan en SQL
-- (matriz en docs/permisos.md, fila 9: cobran admin y recepcion).
--
-- - registrado_por = auth.uid(); precios de public.planes. El cliente no manda
--   usuario, precios ni montos.
-- - NO actualiza la vigencia del alumno: eso es SEC-09, en esta misma
--   transacción. Hasta entonces el front no debe usar esta función.
-- - metodo_pago queda fijo en 'efectivo' (la firma no lo recibe).
-- - PENDIENTE: public.crear_pago_htc (v1) sigue viva porque el front la usa;
--   se retira después de SEC-10.
--
-- security definer + search_path vacío + nombres calificados, igual que mi_rol().
create function public.crear_pago_htc_v2(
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
  v_activo       boolean;
  v_plan         public.planes%rowtype;
  v_inscripcion  public.planes%rowtype;
  v_conceptos    jsonb := '[]'::jsonb;
  v_total        numeric(10,2) := 0;
  v_numero       bigint;
  v_folio        text;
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

  -- 4) Alumno. for update: no lo pueden dar de baja a mitad del cobro.
  select a.activo into v_activo
  from public.alumnos a
  where a.id = p_alumno_id
  for update;

  if not found then
    raise exception 'El alumno no existe' using errcode = 'no_data_found';
  end if;
  if not v_activo then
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

  return v_folio;
end;
$$;

-- Supabase concede EXECUTE a anon por default privileges en public:
-- se revoca explícitamente y solo authenticated puede ejecutarla.
revoke execute on function public.crear_pago_htc_v2(uuid, text, boolean) from public, anon;
grant execute on function public.crear_pago_htc_v2(uuid, text, boolean) to authenticated;
