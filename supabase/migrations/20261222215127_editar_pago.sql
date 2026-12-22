-- SEC-11: RPC editar_pago_htc con bitácora (docs/permisos.md, filas 11 y 16:
-- solo el admin edita pagos, con motivo, y solo el admin lee la bitácora).
--
-- 1) crear_pago_htc_v2 guarda en el concepto del plan una foto de la vigencia:
--      "vigencia": {"dias", "previa", "plan_previo", "hasta"}
--    dias = los que dio el pago (null en clase suelta); previa/plan_previo = el
--    alumno antes del cobro; hasta = la vigencia que dejó el cobro. Así, al
--    editar se quitan exactamente los días que dio ese pago aunque planes.dias
--    haya cambiado después.
-- 2) public.pagos_ediciones: antes, después, motivo, quién y cuándo.
-- 3) public.editar_pago_htc: solo el último pago del alumno; recalcula
--    conceptos, monto y vigencia en SQL, en la misma transacción que la bitácora.
--    Un concepto que no cambia conserva su monto original; uno nuevo (plan
--    distinto o inscripción agregada) toma el precio actual de planes.
--    Regla de vigencia (base = greatest(día del pago en México, previa)):
--    - días → días:  hasta = base + días nuevos.
--    - días → clase: el alumno vuelve a previa / plan_previo y queda con clase.
--    - clase → días: la clase no debe haberse usado; hasta = base + días nuevos.
--    - mismo plan (solo inscripción): la vigencia no cambia.
--    Un cambio de plan se rechaza si el pago no tiene foto (pagos anteriores a
--    esta migración) o si la vigencia del alumno cambió después del pago.
--
-- PENDIENTE (SEC-12): el front sigue con el UPDATE directo; la política
-- pagos_update_admin_temporal y el grant update on pagos se quitan entonces.

-- ==========================================
-- 1) RPC de cobro v2 (igual a BUG-04 + foto de vigencia)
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
  v_hasta        date;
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

    -- BUG-04: una sola inscripción por alumno. Después del for update (paso 4)
    -- y antes del nextval. Va después del chequeo de disponibilidad para que
    -- una inscripción inactiva siga dando ese error.
    if exists (select 1 from public.pagos pg where pg.alumno_id = p_alumno_id) then
      raise exception 'El alumno ya pagó inscripción'
        using errcode = 'invalid_parameter_value';
    end if;

    -- Mismo formato de conceptos que la v1: el front lo lee al editar.
    v_conceptos := v_conceptos || pg_catalog.jsonb_build_object(
      'concepto', 'Inscripción', 'monto', v_inscripcion.precio);
    v_total := v_total + v_inscripcion.precio;
  end if;

  -- SEC-11: la vigencia que dejará este cobro se calcula antes, para guardar
  -- en el concepto del plan una foto de antes y después. editar_pago_htc la
  -- usa para quitar exactamente los días que dio este pago.
  if v_plan.dias is null then
    v_hasta := v_alumno.fecha_vigencia_hasta;
  else
    -- greatest ignora null: sin vigencia cuenta desde hoy.
    v_hasta := greatest(public.hoy_negocio(), v_alumno.fecha_vigencia_hasta) + v_plan.dias;
  end if;

  v_conceptos := v_conceptos || pg_catalog.jsonb_build_object(
    'concepto', v_plan.codigo, 'monto', v_plan.precio,
    'vigencia', pg_catalog.jsonb_build_object(
      'dias', v_plan.dias,
      'previa', v_alumno.fecha_vigencia_hasta,
      'plan_previo', v_alumno.tipo_plan_actual,
      'hasta', v_hasta));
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
    update public.alumnos
    set fecha_vigencia_hasta = v_hasta,
        tipo_plan_actual = v_plan.codigo
    where id = p_alumno_id;
  end if;

  return v_folio;
end;
$$;

revoke execute on function public.crear_pago_htc_v2(uuid, text, boolean) from public, anon;
grant execute on function public.crear_pago_htc_v2(uuid, text, boolean) to authenticated;

-- ==========================================
-- 2) Bitácora de ediciones
-- ==========================================
create table public.pagos_ediciones (
  id           uuid primary key default gen_random_uuid(),
  pago_id      uuid not null references public.pagos(id) on delete restrict,
  -- {conceptos, monto_total, alumno: {fecha_vigencia_hasta, tipo_plan_actual, clase_disponible}}
  antes        jsonb not null,
  despues      jsonb not null,
  motivo       text not null check (pg_catalog.length(pg_catalog.btrim(motivo)) >= 5),
  editado_por  uuid not null references public.usuarios(id),
  editado_en   timestamptz not null default pg_catalog.now()
);

create index pagos_ediciones_pago_id_idx on public.pagos_ediciones (pago_id);

alter table public.pagos_ediciones enable row level security;

-- Solo el admin lee (fila 16). Sin políticas de INSERT/UPDATE/DELETE: solo
-- escribe editar_pago_htc (security definer).
create policy "pagos_ediciones_select_admin"
on public.pagos_ediciones for select
to authenticated
using ((select public.mi_rol()) = 'admin');

-- Permisos de la Data API (SEC-21: cada tabla nueva declara los suyos).
revoke all on public.pagos_ediciones from anon, authenticated;
grant select on public.pagos_ediciones to authenticated;

-- ==========================================
-- 3) RPC de edición
-- ==========================================
create function public.editar_pago_htc(
  p_pago_id uuid,
  p_plan text,
  p_incluir_inscripcion boolean,
  p_motivo text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_usuario            uuid := auth.uid();
  v_rol                text;
  v_motivo             text;
  v_alumno_id          uuid;
  v_alumno             public.alumnos%rowtype;
  v_pago               public.pagos%rowtype;
  v_ultimo             uuid;
  v_concepto_plan      jsonb;
  v_plan_original      text;
  v_tenia_inscripcion  boolean;
  v_foto               jsonb;
  v_foto_nueva         jsonb;
  v_dias_viejos        int;
  v_tipo_esperado      text;
  v_base               date;
  v_plan               public.planes%rowtype;
  v_inscripcion        public.planes%rowtype;
  v_conceptos          jsonb := '[]'::jsonb;
  v_total              numeric(10,2) := 0;
  v_monto_insc         numeric(10,2);
  v_monto_plan         numeric(10,2);
  v_hasta              date;
  v_tipo               text;
  v_clase              boolean;
  v_antes              jsonb;
  v_despues            jsonb;
begin
  -- 1) Sesión y rol (fila 11: solo admin)
  if v_usuario is null then
    raise exception 'Sesión no válida' using errcode = 'insufficient_privilege';
  end if;

  v_rol := public.mi_rol();
  if v_rol is distinct from 'admin' then
    raise exception 'Tu rol no permite editar pagos'
      using errcode = 'insufficient_privilege';
  end if;

  -- 2) Parámetros y motivo (espacios, tabs y saltos de línea no cuentan)
  if p_pago_id is null or p_plan is null or p_incluir_inscripcion is null or p_motivo is null then
    raise exception 'Faltan datos: pago, plan, inscripción y motivo son obligatorios'
      using errcode = 'null_value_not_allowed';
  end if;

  v_motivo := pg_catalog.btrim(p_motivo, E' \t\r\n');
  if pg_catalog.length(v_motivo) < 5 then
    raise exception 'El motivo es obligatorio (mínimo 5 caracteres)'
      using errcode = 'invalid_parameter_value';
  end if;

  -- 3) Bloqueos: primero el alumno (mismo orden que el cobro), luego el pago.
  select p.alumno_id into v_alumno_id from public.pagos p where p.id = p_pago_id;
  if not found then
    raise exception 'El pago no existe' using errcode = 'no_data_found';
  end if;

  select a.* into v_alumno from public.alumnos a where a.id = v_alumno_id for update;
  select p.* into v_pago from public.pagos p where p.id = p_pago_id for update;

  -- 4) Solo el último pago del alumno (el mismo que abre «Editar pago»;
  --    desempate por folio, que crece con la secuencia).
  select p.id into v_ultimo
  from public.pagos p
  where p.alumno_id = v_alumno.id
  order by p.fecha_pago desc nulls last,
           pg_catalog.length(p.folio) desc, p.folio desc
  limit 1;

  if v_ultimo is distinct from p_pago_id then
    raise exception 'Solo se puede editar el último pago del alumno'
      using errcode = 'invalid_parameter_value';
  end if;

  -- 5) Qué tenía el pago
  select c into v_concepto_plan
  from pg_catalog.jsonb_array_elements(v_pago.conceptos) c
  where pg_catalog.lower(c->>'concepto') not in ('inscripción', 'inscripcion')
  limit 1;

  if v_concepto_plan is null then
    raise exception 'No se reconoce el plan de este pago'
      using errcode = 'invalid_parameter_value';
  end if;

  v_plan_original := pg_catalog.lower(v_concepto_plan->>'concepto');
  if v_plan_original = 'mensualidad' then
    v_plan_original := 'mensual';  -- nombre antiguo (normalizarTipoPlan)
  end if;

  v_tenia_inscripcion := exists (
    select 1 from pg_catalog.jsonb_array_elements(v_pago.conceptos) c
    where pg_catalog.lower(c->>'concepto') in ('inscripción', 'inscripcion'));

  v_foto := v_concepto_plan->'vigencia';

  -- 6) Plan nuevo
  select p.* into v_plan
  from public.planes p
  where p.codigo = p_plan and p.tipo = 'plan';

  if not found then
    raise exception 'El plan no existe' using errcode = 'no_data_found';
  end if;
  -- Un plan inactivo no se puede poner; si es el mismo que ya tenía el pago,
  -- se conserva (p. ej. solo se quita la inscripción).
  if not v_plan.activo and p_plan <> v_plan_original then
    raise exception 'El plan está inactivo' using errcode = 'invalid_parameter_value';
  end if;

  -- 7) Inscripción: solo en el primer pago del alumno (BUG-04)
  if p_incluir_inscripcion then
    if exists (select 1 from public.pagos p
               where p.alumno_id = v_alumno.id and p.id <> p_pago_id) then
      raise exception 'La inscripción solo puede ir en el primer pago del alumno'
        using errcode = 'invalid_parameter_value';
    end if;

    -- Solo hace falta si se agrega: si ya estaba, conserva su monto.
    if not v_tenia_inscripcion then
      select p.* into v_inscripcion
      from public.planes p
      where p.codigo = 'inscripcion' and p.tipo = 'inscripcion';

      if not found or not v_inscripcion.activo then
        raise exception 'La inscripción no está disponible'
          using errcode = 'invalid_parameter_value';
      end if;
    end if;
  end if;

  if p_plan = v_plan_original and p_incluir_inscripcion = v_tenia_inscripcion then
    raise exception 'El pago no cambia' using errcode = 'invalid_parameter_value';
  end if;

  -- 8) Vigencia
  v_hasta := v_alumno.fecha_vigencia_hasta;
  v_tipo  := v_alumno.tipo_plan_actual;
  v_clase := v_alumno.clase_disponible;
  v_foto_nueva := v_foto;  -- mismo plan: la foto no cambia

  if p_plan <> v_plan_original then
    if v_foto is null then
      raise exception 'Este pago es anterior al registro de vigencia: no se puede cambiar el plan con seguridad'
        using errcode = 'invalid_parameter_value';
    end if;

    v_dias_viejos := (v_foto->>'dias')::int;  -- null: era clase suelta

    -- La vigencia del alumno tiene que seguir siendo la que dejó este pago.
    v_tipo_esperado := case when v_dias_viejos is null
                            then v_foto->>'plan_previo' else v_plan_original end;
    if v_alumno.fecha_vigencia_hasta is distinct from (v_foto->>'hasta')::date
       or v_alumno.tipo_plan_actual is distinct from v_tipo_esperado then
      raise exception 'La vigencia del alumno cambió después de este pago; no se puede recalcular con seguridad'
        using errcode = 'invalid_parameter_value';
    end if;

    -- Misma base que usó el cobro (SEC-09): el día del pago en México.
    v_base := greatest(public.hoy_negocio(v_pago.fecha_pago), (v_foto->>'previa')::date);

    if v_dias_viejos is null then
      -- Era clase suelta: solo se puede cambiar si la clase no se usó.
      if not coalesce(v_alumno.clase_disponible, false) then
        raise exception 'La clase de este pago ya se usó en un check-in; no se puede cambiar el plan'
          using errcode = 'invalid_parameter_value';
      end if;
      v_clase := false;
    end if;

    if v_plan.dias is null then
      -- Pasa a clase suelta: el alumno vuelve a como estaba antes del cobro.
      if v_dias_viejos is not null and coalesce(v_alumno.clase_disponible, false) then
        raise exception 'El alumno ya tiene una clase disponible'
          using errcode = 'invalid_parameter_value';
      end if;
      v_hasta := (v_foto->>'previa')::date;
      v_tipo  := v_foto->>'plan_previo';
      v_clase := true;
    else
      v_hasta := v_base + v_plan.dias;
      v_tipo  := v_plan.codigo;
    end if;

    v_foto_nueva := pg_catalog.jsonb_build_object(
      'dias', v_plan.dias,
      'previa', v_foto->'previa',
      'plan_previo', v_foto->'plan_previo',
      'hasta', v_hasta);
  end if;

  -- 9) Conceptos y monto (mismo formato que el cobro). Un concepto que no
  --    cambia conserva el monto que se cobró; solo uno nuevo (plan distinto o
  --    inscripción agregada) toma el precio actual de planes.
  if p_incluir_inscripcion then
    if v_tenia_inscripcion then
      select (c->>'monto')::numeric into v_monto_insc
      from pg_catalog.jsonb_array_elements(v_pago.conceptos) c
      where pg_catalog.lower(c->>'concepto') in ('inscripción', 'inscripcion')
      limit 1;
    else
      v_monto_insc := v_inscripcion.precio;
    end if;
    v_conceptos := v_conceptos || pg_catalog.jsonb_build_object(
      'concepto', 'Inscripción', 'monto', v_monto_insc);
    v_total := v_total + v_monto_insc;
  end if;

  if p_plan = v_plan_original then
    v_monto_plan := (v_concepto_plan->>'monto')::numeric;
  else
    v_monto_plan := v_plan.precio;
  end if;

  v_conceptos := v_conceptos || (
    pg_catalog.jsonb_build_object('concepto', v_plan.codigo, 'monto', v_monto_plan)
    || case when v_foto_nueva is null then '{}'::jsonb
            else pg_catalog.jsonb_build_object('vigencia', v_foto_nueva) end);
  v_total := v_total + v_monto_plan;

  -- 10) Guardar todo en la misma transacción
  v_antes := pg_catalog.jsonb_build_object(
    'conceptos', v_pago.conceptos,
    'monto_total', v_pago.monto_total,
    'alumno', pg_catalog.jsonb_build_object(
      'fecha_vigencia_hasta', v_alumno.fecha_vigencia_hasta,
      'tipo_plan_actual', v_alumno.tipo_plan_actual,
      'clase_disponible', v_alumno.clase_disponible));

  v_despues := pg_catalog.jsonb_build_object(
    'conceptos', v_conceptos,
    'monto_total', v_total,
    'alumno', pg_catalog.jsonb_build_object(
      'fecha_vigencia_hasta', v_hasta,
      'tipo_plan_actual', v_tipo,
      'clase_disponible', v_clase));

  -- Se conservan folio, fecha_pago, alumno_id, metodo_pago y registrado_por.
  update public.pagos
  set conceptos = v_conceptos,
      monto_total = v_total,
      editado = true
  where id = p_pago_id;

  if p_plan <> v_plan_original then
    update public.alumnos
    set fecha_vigencia_hasta = v_hasta,
        tipo_plan_actual = v_tipo,
        clase_disponible = v_clase
    where id = v_alumno.id;
  end if;

  insert into public.pagos_ediciones (pago_id, antes, despues, motivo, editado_por)
  values (p_pago_id, v_antes, v_despues, v_motivo, v_usuario);

  return v_pago.folio;
end;
$$;

revoke execute on function public.editar_pago_htc(uuid, text, boolean, text) from public, anon;
grant execute on function public.editar_pago_htc(uuid, text, boolean, text) to authenticated;
