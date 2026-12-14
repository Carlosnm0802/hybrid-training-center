# Auditoría v1 — Hybrid Training Center

**Fecha:** 14 de diciembre de 2026
**Alcance:** código del repo (commit `ef1d369`) + `DIAGNOSTICO.md`. No se revisó la configuración del proyecto de Supabase en la nube.
**Veredicto:** la v1 sirve como demo, pero **no debe guardar datos reales** hasta cerrar los hallazgos críticos (tickets P0 de `docs/BACKLOG.md`).

---

## 1. Seguridad

| # | Severidad | Hallazgo | Dónde | Ticket |
|---|---|---|---|---|
| S1 | Crítica | Todas las políticas RLS son `TO authenticated USING (true)`. Si el registro público de Supabase Auth está activo (viene así por defecto), cualquiera con la llave pública (está en el repo) puede crear una cuenta y leer, editar o borrar alumnos, pagos y condiciones médicas. | `supabase_schema.sql` (RLS) | SEC-01, SEC-03..05 |
| S2 | Crítica | Los roles (`admin`, `recepcion`, `coach`) solo tienen un CHECK; ninguna política los consulta. Un coach puede editar o borrar pagos llamando a la API. | `supabase_schema.sql` | SEC-02..05, SEC-19 |
| S3 | Alta | XSS almacenado: `nombre_completo` (y otros campos) entran a `innerHTML` y a `onclick="…('${nombre}')"` con un escape que solo cubre `'`. La sesión vive en localStorage, así que un nombre malicioso puede robar la sesión. | `js/alumnos.js`, `js/checkin.js`, `js/dashboard.js` | SEC-13..15 |
| S4 | Alta | `crear_pago_htc` es `SECURITY DEFINER` pero acepta `p_registrado_por` y `p_monto_total` desde el navegador: se puede registrar un pago con cualquier monto a nombre de otro usuario. Los precios están escritos en `pagos.js` y en `alumnos.html`. | `supabase_schema.sql`, `js/pagos.js` | SEC-07, SEC-08, SEC-10 |
| S5 | Alta | `FOR ALL` permite DELETE en pagos, y `ON DELETE CASCADE` borra el historial de pagos y check-ins al borrar un alumno. | `supabase_schema.sql` | SEC-05, SEC-06 |
| S6 | Media | La edición de pagos es un `UPDATE` directo que sobrescribe; solo queda `editado = true`, sin quién, cuándo, antes/después ni motivo. | `js/pagos.js` (`guardarEdicionPago`) | SEC-11, SEC-12 |
| S7 | Media | Sin restricciones de formato o longitud en BD (teléfono, email, monto > 0, conceptos no vacío). | `supabase_schema.sql` | SEC-17 |
| S8 | Media | Librerías desde CDN sin versión fija (`supabase-js@2`, `chart.js`). | `*.html` | SEC-18, ARQ-02 |
| S9 | Media | Sin respaldos documentados ni separación entre demo (repo público) y producción. | — | OPS-01..03 |
| S10 | Legal | Se captura condición médica (dato personal sensible según la LFPDPPP de 2025) sin aviso de privacidad ni consentimiento expreso y por escrito. El responsable es el dueño del gimnasio; el sistema debe facilitarle cumplir. *No es asesoría legal.* | `alta-alumno.html` | OPS-04, OPS-05 |

Nota: la llave `sb_publishable_…` en el cliente es normal; el problema no es que sea pública, sino que RLS no protege nada detrás de ella.

## 2. Errores de lógica de negocio

| # | Error | Dónde | Ticket |
|---|---|---|---|
| B1 | Comprar una clase suelta pone `fecha_vigencia_hasta = null` y borra una mensualidad vigente. | `actualizarEstadoAlumnoPorPlan` | SEC-09 |
| B2 | Renovar antes de vencer cuenta desde hoy y se pierden los días restantes. | `calcularNuevaVigencia` | SEC-09 |
| B3 | `toISOString()` usa UTC: después de las 18:00 (hora de México) la vigencia queda con un día de más. | `js/utils.js` | SEC-09 |
| B4 | Pago y actualización de vigencia son dos llamadas separadas; si la segunda falla, queda un pago sin vigencia. Igual con el consumo de la clase suelta en el check-in (su error ni se revisa). | `procesarPago`, `registrarCheckin` | SEC-09, SEC-16 |
| B5 | «Primer pago» se decide por `fecha_vigencia_hasta == null`: a quien solo compra clases sueltas se le ofrece la inscripción cada vez. | `abrirModalPago` | BUG-04 |

## 3. Correcciones al DIAGNOSTICO.md

- «Autenticación 100% / RLS bien definidas»: incorrecto, ver S1 y S2.
- «Supabase no debería permitir `<script>`»: Postgres guarda cualquier texto; el escape es responsabilidad del front (S3).
- Lo marcado como «crítico» (email, PDF, portal del alumno, notificaciones) no bloquea producción; lo que la bloquea es la sección 1. Un recibo imprimible (OPS-06) basta para sustituir el papel.
- «Sin navegación por teclado»: los inputs nativos sí se recorren con Tab; el problema real está en los modales (A11Y-01).
- «Sin caché de sesión»: supabase-js ya guarda la sesión en localStorage.
- Paginación en servidor, minificación, rate limiting y Sentry: innecesarios para 50–80 alumnos y 3–4 usuarios. Fuera de alcance.

## 4. Fuera de alcance de la v1.1

Email transaccional, portal del alumno, horarios y capacidad de clases, notificaciones de vencimiento, reportes avanzados. Se retoman cuando el gimnasio use el sistema a diario.
