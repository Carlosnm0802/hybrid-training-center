-- SEC-23: GRANT por columna en alumnos. La vigencia solo cambia por las RPC.
--
-- - authenticated pierde el INSERT/UPDATE de tabla completa (SEC-21,
--   20261221220201_grants_data_api.sql; esa migración no se edita) y recibe
--   permisos solo en las columnas de datos personales.
-- - fecha_vigencia_hasta, tipo_plan_actual y clase_disponible quedan fuera:
--   solo las cambian crear_pago_htc_v2, editar_pago_htc y registrar_checkin,
--   que son security definer con dueño postgres y no dependen de estos GRANT.
-- - id y fecha_alta tampoco: los pone la BD (default).
-- - activo: no en el INSERT (el alta siempre nace activa por el default);
--   sí en el UPDATE, y el trigger alumnos_validar_activo (SEC-06) sigue
--   dejando el cambio solo al admin. La rama de INSERT de ese trigger ya no se
--   alcanza desde authenticated y queda como segunda barrera.
-- - SELECT de tabla completa, RLS y triggers no cambian.
--
-- OJO: cada columna nueva de alumnos que el front deba escribir (por ejemplo
-- consentimiento_at y aviso_version de OPS-05) tiene que agregarse aquí a mano,
-- en una migración nueva, o el front recibirá permission denied.

-- Quita el INSERT/UPDATE de tabla (y cualquier GRANT por columna previo).
revoke insert, update on public.alumnos from authenticated;

grant insert (
  nombre_completo,
  telefono,
  email,
  modalidad,
  condicion_medica,
  contacto_emergencia_nombre,
  contacto_emergencia_telefono
) on public.alumnos to authenticated;

grant update (
  nombre_completo,
  telefono,
  email,
  modalidad,
  condicion_medica,
  contacto_emergencia_nombre,
  contacto_emergencia_telefono,
  activo
) on public.alumnos to authenticated;
