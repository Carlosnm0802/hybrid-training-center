-- SEC-17: CHECKs en BD. La BD rechaza datos inválidos aunque alguien se salte
-- el front. Cada constraint tiene nombre explícito: el error dice qué regla falló.
--
-- alumnos
-- - nombre_completo: texto real (no solo espacios), máximo 120 caracteres
--   (sobra para nombres con dos apellidos; cabe en la tabla y el ticket).
-- - telefono: exactamente 10 dígitos, sin espacios ni prefijo. El front
--   normaliza antes de mandar (quita lo que no es dígito y el 52 inicial);
--   la BD no normaliza, solo valida.
-- - contacto_emergencia_telefono: 10 dígitos o null.
-- - email: formato básico algo@algo.algo, sin espacios; máximo 254 (límite
--   práctico de una dirección, RFC 5321).
-- - condicion_medica: máximo 500 (texto libre de unas líneas; dato sensible:
--   lo justo).
-- - contacto_emergencia_nombre: máximo 120, igual que el nombre del alumno.
-- - No se toca el CHECK de tipo_plan_actual: es SEC-22.
--
-- pagos
-- - monto_total > 0.
-- - conceptos: arreglo jsonb no vacío. El case evita llamar a
--   jsonb_array_length con algo que no sea arreglo (daría error, no false).
--
-- planes
-- - Un plan (tipo = 'plan') cuesta más de 0: con monto_total > 0, un plan
--   gratis haría fallar el cobro a la mitad; así el error sale al guardar el
--   plan. La inscripción puede seguir en 0 (el CHECK precio >= 0 se queda).
--
-- Antes de aplicar en producción: correr la consulta de solo lectura de la
-- entrega de SEC-17. Agregar un CHECK valida las filas existentes, y la
-- migración falla completa si alguna fila lo viola.

-- ==========================================
-- alumnos
-- ==========================================
alter table public.alumnos
  add constraint alumnos_nombre_no_vacio
    check (char_length(btrim(nombre_completo)) > 0),
  add constraint alumnos_nombre_largo
    check (char_length(nombre_completo) <= 120),
  add constraint alumnos_telefono_10_digitos
    check (telefono ~ '^[0-9]{10}$'),
  add constraint alumnos_tel_emergencia_10_digitos
    check (contacto_emergencia_telefono is null or contacto_emergencia_telefono ~ '^[0-9]{10}$'),
  add constraint alumnos_email_formato
    check (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  add constraint alumnos_email_largo
    check (char_length(email) <= 254),
  add constraint alumnos_condicion_medica_largo
    check (condicion_medica is null or char_length(condicion_medica) <= 500),
  add constraint alumnos_contacto_nombre_largo
    check (contacto_emergencia_nombre is null or char_length(contacto_emergencia_nombre) <= 120);

-- ==========================================
-- pagos
-- ==========================================
alter table public.pagos
  add constraint pagos_monto_positivo
    check (monto_total > 0),
  add constraint pagos_conceptos_arreglo_no_vacio
    check (case when jsonb_typeof(conceptos) = 'array'
                then jsonb_array_length(conceptos) > 0
                else false end);

-- ==========================================
-- planes
-- ==========================================
alter table public.planes
  add constraint planes_plan_precio_positivo
    check (tipo <> 'plan' or precio > 0);
