# Backlog v1.1 — Hybrid Training Center

Tickets de 30–60 min. El seguimiento (estado) vive en la hoja «HTC backlog v1.1»; este archivo es la referencia en el repo.
Regla: un ticket = una rama o un commit, con su ID en el mensaje (`SEC-04: RLS por rol en alumnos`).

Prioridades: **P0** seguridad e integridad · **P1** operación · **ARQ** arquitectura · **P2** funcional · **P3** calidad.

## Dic 15–19
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| DOC-03 | Migraciones versionadas | 45 | `supabase/migrations/001_schema.sql` refleja lo actual; cada cambio de BD es un archivo nuevo | — |
| ARQ-01 | Supabase CLI y entorno local | 60 | `supabase start` levanta la BD con las migraciones; los SEC se prueban en local | DOC-03 |
| SEC-01 | Cerrar registro público | 30 | Registro desactivado en Auth; usuarios desconocidos eliminados; cada usuario tiene fila en `usuarios` | — |
| SEC-02 | Matriz de permisos con el dueño | 30 | `docs/permisos.md` con rol × acción aprobado | — |
| SEC-03 | Función `mi_rol()` | 30 | `stable security definer`, devuelve rol de `auth.uid()` o null | SEC-01, ARQ-01 |
| SEC-04 | RLS de alumnos y checkins | 60 | SELECT/INSERT/UPDATE por rol con WITH CHECK; sin DELETE; sin fila en `usuarios` no ve nada | SEC-02, SEC-03 |
| SEC-05 | RLS de pagos y usuarios | 45 | Pagos: solo SELECT directo; escritura solo por RPC. Usuarios: solo admin escribe | SEC-04 |
| SEC-06 | RESTRICT + baja lógica | 30 | FKs a alumnos con ON DELETE RESTRICT; `alumnos.activo` | — |
| SEC-07 | Tabla `planes` | 45 | precio y días por plan + inscripción; staff lee, admin escribe | SEC-03 |
| SEC-21 | GRANT explícitos para la Data API | 45 | Tras `db reset` las pruebas SQL pasan; `authenticated` sin DELETE; `anon` sin permisos en tablas | SEC-08 |
| SEC-13 | `escapeHtml()` + checkin.js | 60 | Datos de BD escapados en innerHTML; sin onclick inline | — |
| SEC-14 | XSS en alumnos.js y dashboard.js | 60 | Cero `${…}` con datos de BD sin escapar | SEC-13 |
| SEC-15 | Prueba de XSS | 30 | `<img src=x onerror=alert(1)>` y `O'Brien "El Toro"` se ven como texto | SEC-14 |
| OPS-01 | Plan de Supabase + primer respaldo | 45 | Export completo fuera de Supabase y pasos de restauración | — |

## Dic 22–26
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| SEC-08 | RPC de cobro v2: monto y usuario | 60 | `crear_pago_htc(alumno, plan, inscripcion)` con `auth.uid()`, rol validado, precios de `planes` | SEC-05, SEC-07 |
| SEC-09 | RPC de cobro v2: vigencia atómica | 60 | Vigencia en la misma transacción, hora de México, base = max(hoy, vigencia actual); clase suelta no borra mensualidad | SEC-08 |
| BUG-04 | «Primer pago» por pagos existentes | 30 | Inscripción solo si el alumno no tiene pagos | SEC-09 |
| SEC-10 | Front usa RPC v2 y `planes` | 60 | pagos.js sin cálculo de monto ni update directo; sin `data-precio` | SEC-09 |
| SEC-11 | RPC `editar_pago_htc` + bitácora | 60 | `pagos_ediciones` con antes, después, motivo, quién y cuándo | SEC-08 |
| SEC-12 | Front: editar con confirmación y motivo | 45 | Modal muestra antes → después y exige motivo | SEC-11 |
| SEC-16 | RPC `registrar_checkin` | 60 | Check-in + consumo de clase en una transacción | SEC-05 |
| SEC-17 | CHECKs en BD | 45 | Longitudes, teléfono 10 dígitos, email, monto > 0, conceptos no vacío | — |

## Dic 29 – Ene 2
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| SEC-23 | Cerrar el UPDATE directo de la vigencia en alumnos | 45 | authenticated solo tiene INSERT/UPDATE en las columnas de datos personales de alumnos (GRANT por columna); `fecha_vigencia_hasta`, `tipo_plan_actual` y `clase_disponible` solo cambian por las RPC. Recepción recibe permission denied al intentar cambiarlas; el alta y editar nombre/teléfono siguen funcionando | SEC-16 |
| SEC-22 | `tipo_plan_actual` con FK a planes | 45 | CHECK (con NULL, acepta cualquier texto) reemplazado por FK a `planes(codigo)`; valores existentes corregidos antes; un plan nuevo se cobra sin tocar código. Antes de FUN-06 | SEC-09 |
| SEC-18 | Fijar versiones de CDN | 30 | Versión exacta en las 5 páginas (temporal hasta ARQ-02) | — |
| SEC-19 | Prueba de permisos por rol | 60 | Script demuestra: sin rol no lee; coach no edita pagos; nadie borra pagos | SEC-05, SEC-11 |
| SEC-20 | Cuentas individuales | 30 | Una cuenta por persona; contraseña mínima en Auth | SEC-01 |
| OPS-03 | App en Cloudflare y portafolio en Pages | 60 | Sin proyecto demo (plan gratuito: 2 activos). App como Worker de Cloudflare desde `main`; `supabaseClient.js` elige BD por dominio exacto y cualquier otro dominio no se conecta; `.assetsignore` publica solo la app; `portafolio/` estático en GitHub Pages con Actions; `docs/despliegue.md` | SEC-19 |
| OPS-04 | Aviso de privacidad ([borrador](aviso-privacidad.md)) | 60 | Simplificado en el alta + integral enlazado; revisado por el dueño | — |
| SEC-24 | La lista de alumnos pide solo lo que muestra | 30 | alumnos.js, checkin.js y dashboard.js piden a Supabase solo las columnas que usan (nada de `select('*')`); condición médica y contacto de emergencia ya no viajan al navegador en listas. Comprobado en la pestaña Network | OPS-04 |

## Ene 5–11
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| ARQ-02 | Vite multipágina + deploy a Cloudflare | 60 | `npm run dev/build`; deps por npm (fin de los CDN de SEC-18); el Worker de Cloudflare publica `dist/` (build `npm run build`, assets `dist`), no GitHub Pages | SEC-19 |
| ARQ-03 | utils, auth y checkin a módulos ES | 60 | `lib/fechas.js`, `lib/html.js`; sin `window.*` en checkin | ARQ-02 |
| ARQ-04 | alumnos, pagos y dashboard a módulos ES | 60 | Sin globales ni onclick inline en todo el proyecto | ARQ-03 |
| QA-01 | Configurar pruebas | 30 | `npm test` corre sobre `src/lib/` | ARQ-03 |
| OPS-05 | Consentimiento para datos de salud | 45 | Checkbox obligatorio; `consentimiento_at`, `aviso_version` | OPS-04 |
| OPS-02 | Respaldo semanal | 45 | Rutina documentada y restauración probada en demo | OPS-01 |

## Ene 12–18
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| ARQ-05 | Capa `services/` + `.env` | 60 | Solo `services/` usa Supabase; `.env.example` en el repo; las variables `.env` por entorno reemplazan el selector por dominio de OPS-03 en `supabaseClient.js` | ARQ-04 |
| QA-02 | Pruebas de fechas y estado | 60 | Casos con fechas fijas, incluida 23:00 hora de México | QA-01 |
| QA-03 | Unificar estado del alumno | 45 | `estadoAlumno()` en `lib/estado.js` usada en alumnos y check-in | QA-02 |
| OPS-06 | Recibo imprimible | 60 | `recibo.html?folio=…` con botón de imprimir | ARQ-05 |
| ARQ-06 | Tipos generados + JSDoc/checkJs | 60 | `supabase gen types`; checkJs sin errores en services/ y lib/ | ARQ-05 |

## Ene 19–25
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| FUN-01 | Editar alumno | 60 | Modal con la validación del alta | ARQ-05 |
| FUN-02 | Baja y reactivación | 45 | `activo`; inactivos fuera de check-in y conteos; filtro | SEC-06, ARQ-05 |
| FUN-03 | Historial de pagos | 60 | Folio, monto, quién cobró, si fue editado | ARQ-05 |
| FUN-04 | Validación en el front | 30 | Igual a los CHECK de SEC-17 | SEC-17 |
| QA-04 | Pruebas SQL del cobro | 60 | Renovación anticipada, clase con mensual activo, plan inválido, inactivo, sin rol | SEC-09, ARQ-01 |
| QA-05 | Actions para pruebas | 30 | `npm test` en cada push; bloquea deploy si falla | QA-02, ARQ-02 |

## Ene 26 – Feb 1
| ID | Ticket | Min | Hecho cuando | Depende |
|---|---|---|---|---|
| FUN-05 | Corte de caja del día | 60 | Pagos del día por usuario, total y CSV | ARQ-05 |
| DOC-01 | README de instalación | 60 | Diagrama, Supabase local, migraciones, .env, deploy | ARQ-05 |
| DOC-02 | Guía de recepción | 45 | 1 página: cobrar, check-in, editar, sin internet | SEC-12 |
| A11Y-01 | Accesibilidad básica | 60 | label for=, alt, foco visible, Escape cierra modales, contraste | — |
