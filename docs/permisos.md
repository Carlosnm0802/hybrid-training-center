# Matriz de permisos — SEC-02

**Estado:** APROBADO por el dueño del gimnasio el 15 de diciembre de 2026.
**Última revisión:** 15 de diciembre de 2026.

Esta matriz es la fuente de verdad para las políticas RLS (SEC-04, SEC-05) y las RPC (SEC-08, SEC-11, SEC-16). Si cambia, se cambia aquí primero y después en una migración nueva.

## Roles

| Rol | Quién es |
|---|---|
| `admin` | Dueño o encargado. Control total, incluido dinero y usuarios. |
| `recepcion` | Persona en mostrador: alta de alumnos, cobro y check-in. |
| `coach` | Entrenador: ve quién viene y registra asistencia. |
| *(sin rol)* | Cuenta de Auth sin fila en `usuarios`, o con `usuarios.activo = false` (SEC-20). **No ve ni hace nada.** |

## Matriz

| # | Acción | admin | recepcion | coach | Se aplica en |
|---|---|:-:|:-:|:-:|---|
| 1 | Ver lista de alumnos (nombre, modalidad, plan, vigencia) | ✅ | ✅ | ✅ | RLS SELECT `alumnos` |
| 2 | Ver teléfono, email y contacto de emergencia | ✅ | ✅ | ✅ | RLS SELECT `alumnos` |
| 3 | Ver condición médica | ✅ | ✅ | ✅ | RLS SELECT `alumnos` |
| 4 | Dar de alta alumnos | ✅ | ✅ | ❌ | RLS INSERT `alumnos` |
| 5 | Editar datos de un alumno | ✅ | ✅ | ❌ | RLS UPDATE `alumnos` |
| 6 | Dar de baja o reactivar alumnos (`activo`) | ✅ | ❌ | ❌ | RPC o RLS UPDATE |
| 7 | Registrar check-in | ✅ | ✅ | ✅ | RPC `registrar_checkin` |
| 8 | Ver historial de check-ins | ✅ | ✅ | ✅ | RLS SELECT `checkins` |
| 9 | Cobrar (crear pago) | ✅ | ✅ | ❌ | RPC `crear_pago_htc` |
| 10 | Ver pagos de un alumno | ✅ | ✅ | ❌ | RLS SELECT `pagos` |
| 11 | Editar un pago (exige motivo, queda en bitácora) | ✅ | ❌ | ❌ | RPC `editar_pago_htc` |
| 12 | Borrar un pago | ❌ | ❌ | ❌ | Sin política DELETE |
| 13 | Ver ingresos totales y corte de caja | ✅ | ✅ | ❌ | RLS / RPC |
| 14 | Cambiar precios de planes | ✅ | ❌ | ❌ | RLS `planes` |
| 15 | Crear usuarios y asignar roles | ✅ | ❌ | ❌ | Panel de Supabase + RLS `usuarios` |
| 16 | Ver la bitácora de ediciones de pagos | ✅ | ❌ | ❌ | RLS SELECT `pagos_ediciones` |

✅ permitido · ❌ prohibido

## Preguntas para el dueño

1. **¿El coach necesita ver la condición médica?** Puede ser útil por seguridad en clase, pero es un dato personal sensible: conviene que solo lo vea quien lo necesita. Opción intermedia: el coach ve solo un aviso «tiene condición médica» y recepción le da el detalle.
2. **¿El coach necesita teléfono y contacto de emergencia?** Mismo criterio que la anterior.
3. **¿Recepción puede ver el total de ingresos del día?** Útil para el corte de caja; algunos dueños prefieren que solo lo vea el admin.
4. **Si recepción cobra mal, ¿quién lo corrige?** La propuesta es que solo el admin edite pagos (fila 11). Si el dueño no está seguido en el gimnasio, quizá recepción también debería poder hacerlo con motivo obligatorio.
5. **¿Habrá más de un admin?**

## Respuestas del dueño

| # | Decisión | Fecha |
|---|---|---|
| 1 | Sí: el coach ve la condición médica | 2026-12-15 |
| 2 | Sí: el coach ve teléfono, email y contacto de emergencia | 2026-12-15 |
| 3 | Sí: recepción ve ingresos y corte de caja | 2026-12-15 |
| 4 | Se aprueba la propuesta: solo el admin edita pagos, con motivo obligatorio | 2026-12-15 |
| 5 | Sin decisión específica; por ahora un admin. Otro admin se agrega desde el panel de Supabase con su fila en `usuarios` | 2026-12-15 |
| 6 | Solo se cobra en efectivo: `metodo_pago` queda fijo en `'efectivo'` en `crear_pago_htc_v2` y la pantalla de cobro no tiene selector de método (SEC-10) | 2026-12-22 |
| 7 | Recepción puede desmarcar la inscripción en el primer pago. La BD solo impide cobrarla dos veces: se cobra únicamente si el alumno no tiene pagos (BUG-04) | 2026-12-22 |

## Notas de implementación

- Filas 1–3: los tres roles leen `alumnos` completo, así que basta una política SELECT con `mi_rol() IS NOT NULL`; no hace falta vista ni permisos por columna.
- La condición médica es un dato sensible: el aviso de privacidad (OPS-04) debe decir que la ven recepción y coaches por seguridad en clase.
- Las acciones que mueven dinero (9, 11) o cambian estado (6, 7) van por RPC con `mi_rol()`; el front no escribe esas tablas directo.
- Fila 12: ningún rol borra pagos. Una corrección se hace editando con motivo, nunca borrando.
- Fila 15 y SEC-20: una cuenta por persona. A quien se va no se le borra la cuenta (sus pagos, check-ins y ediciones apuntan a `usuarios`): se pone `activo = false` y `mi_rol()` devuelve null. Nadie se cambia su propio rol ni se desactiva (trigger `usuarios_proteger_propio`). Procedimiento en `docs/operacion.md`.
