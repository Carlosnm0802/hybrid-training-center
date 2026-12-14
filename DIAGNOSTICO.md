# 📋 DIAGNÓSTICO - Hybrid Training Center

**Fecha del diagnóstico:** 14 de diciembre de 2024  
**Versión:** MVP funcional con integración Supabase

---

## 📌 Descripción del Proyecto

**Hybrid Training Center** es una **plataforma web de gestión de membresías** para un gimnasio boutique de entrenamiento híbrido (boxeo + funcional) ubicado en México.

### Contexto
- **Problema:** El gimnasio usaba recibos de papel + cuaderno manuscrito sin persistencia de datos
- **Solución:** Sistema digital todo-en-uno que reemplaza:
  - ✅ Registro de alumnos (formulario de alta)
  - ✅ Control de pagos (facturas digitales con folio único)
  - ✅ Vigencia de membresías (cálculo automático por plan)
  - ✅ Check-in de asistencia (búsqueda + alerta visual)
  - ✅ Dashboard operativo (resumen de alumnos, ingresos, distribución por modalidad)

### Stack Tecnológico
- **Frontend:** HTML5 + CSS3 + JavaScript vanilla (sin frameworks)
- **Backend:** Supabase (Postgres + Auth + RLS)
- **Hosting:** GitHub Pages (sitio estático)
- **Base de datos:** Supabase Postgres con RLS habilitado

### Roles y Control de Acceso
- **Admin:** Gestión completa (alumnos, pagos, usuarios)
- **Recepción:** Alumnos, pagos, check-in
- **Coach:** Acceso similar a recepción

---

## ✅ QUÉ FUNCIONA BIEN

### Autenticación y Seguridad
- ✅ **Login con Supabase Auth** funcional (email/password)
- ✅ **Protección de rutas:** Redirección automática a login si no hay sesión
- ✅ **RLS (Row Level Security)** habilitada en todas las tablas
- ✅ **Toggle de visibilidad de contraseña** con iconos SVG intuitivos
- ✅ **Logout limpio** que destruye la sesión

### Gestión de Alumnos
- ✅ **Alta de alumno completa:** Formulario captura todos los datos requeridos (nombre, teléfono, email, modalidad, condición médica, contacto emergencia)
- ✅ **Listado de alumnos con paginación:** 10 alumnos por página, navegable
- ✅ **Filtros funcionales:**
  - Por modalidad (boxeo, híbrido, combo)
  - Por estado (activo, vencido, sin plan)
  - Por texto (búsqueda en nombre)
- ✅ **Indicadores visuales claros:**
  - Verde para alumnos activos
  - Rojo para vencidos
  - Amarillo para sin plan
- ✅ **Información de vigencia visible** (días restantes, fecha de vencimiento)

### Gestión de Pagos
- ✅ **Registro de pago con folio único automático** (HTC-00001, HTC-00002...)
- ✅ **Función SQL `crear_pago_htc()`** genera folios sin colisiones (transaccional)
- ✅ **Conceptos combinados:** Un solo pago puede incluir inscripción + plan
- ✅ **Detección automática del primer pago:** Si es el primer pago, ofrece automáticamente agregar inscripción ($150)
- ✅ **Cálculo correcto de vigencia:** 
  - Clase suelta: 1 entrada (sin fecha límite previa)
  - Semana: +7 días
  - Mensual: +30 días
  - Combo: +30 días (ambas modalidades)
- ✅ **Edición de último pago:** Permite corregir monto/conceptos después del registro
- ✅ **Campo `editado` flag:** Registra si un pago fue corregido

### Check-in
- ✅ **Búsqueda rápida de alumno** con debounce (delay de 300ms)
- ✅ **Alertas visuales según estado:**
  - Verde: Plan vigente (muestra días restantes)
  - Verde: Tiene clase suelta disponible
  - Rojo: Sin vigencia y sin clase → "REQUIERE PAGO"
- ✅ **Confirmación manual** si alumno está vencido (recepcionista decide si lo deja pasar)
- ✅ **No bloquea acceso** (solo alerta, decisión a recepción)
- ✅ **Historial de últimos check-ins** mostrado en página

### Dashboard
- ✅ **Resumen de alumnos activos** (con estado y días restantes)
- ✅ **Contadores rápidos:**
  - Total de alumnos
  - Pagos registrados hoy
  - Ingresos totales
  - Distribución de alumnos por modalidad
- ✅ **Check-ins del día** con hora exacta
- ✅ **Gráfico visual** de distribución por modalidad (pie chart)

### Base de Datos
- ✅ **Schema Supabase actualizado** con todas las tablas necesarias
- ✅ **Secuencia de folios `pagos_folio_seq`** para evitar duplicados
- ✅ **Triggers y validaciones SQL** (CHECK constraints en modalidad, rol, etc.)
- ✅ **Políticas RLS bien definidas** (solo usuarios autenticados pueden acceder)
- ✅ **Foreign keys** correctamente configuradas
- ✅ **Timestamps** automáticos con `DEFAULT NOW()`

### Interfaz de Usuario
- ✅ **Diseño oscuro atlético** (inspiración gimnasio/crossfit)
- ✅ **Paleta de colores coherente** (rojo #d32f2f como acento)
- ✅ **Responsive básico** (funciona en móvil/tablet/desktop)
- ✅ **Modales para pagos** (abierto/cerrado)
- ✅ **Botones deshabilitados durante carga** (evita doble-click)
- ✅ **Mensajes de éxito/error claros** con colores diferenciados
- ✅ **Iconos SVG** integrados (ojo contraseña, etc.)

### Código
- ✅ **Separación de módulos** (auth.js, alumnos.js, pagos.js, checkin.js, utils.js)
- ✅ **DOMContentLoaded listeners** bien organizados
- ✅ **Manejo de errores básico** (try/catch en llamadas Supabase)
- ✅ **Uso de `const` y `let`** (no `var`)
- ✅ **Validación de entrada** en formularios (trim, checks de vacío)

---

## ❌ QUÉ FALLA O ESTÁ INCOMPLETO

### Crítico - Bloquea uso en producción
- ❌ **Email transaccional (Fase 2):** No hay envío de recibos por email (Resend + Edge Functions aún no implementados)
- ❌ **Recibos en PDF:** Solo se genera un número de folio, no un PDF descargable/imprimible
- ❌ **Portal del alumno:** Los alumnos no pueden ver su propio historial de pagos/vigencia (solo staff)
- ❌ **Notificaciones:** No hay alertas cuando se vence una membresía próximamente

### Funcionalidad
- ❌ **Edición de alumno existente:** Formulario de alta funciona, pero no hay pantalla para editar datos de alumno ya registrado
- ❌ **Eliminación de alumnos:** No existe opción de dar de baja/eliminar un alumno
- ❌ **Historial completo de pagos por alumno:** Solo se muestra el último pago editable; no hay vista del histórico completo
- ❌ **Búsqueda avanzada en alumnos:** Los filtros no se pueden combinar (ej: "boxeo" + "vencido" a la vez) — es un filtro por vez
- ❌ **Cambio de plan pendiente:** Si un alumno quiere cambiar de plan durante su vigencia (ej: pasar de mensual a combo), no hay flujo específico
- ❌ **Clase suelta — control de consumo:** No hay interfaz para "consumir" la clase suelta manualmente si no se usa en check-in

### Reporte y Análisis (Fase 2)
- ❌ **Reportes PDF:** No hay exportación de movimientos de caja
- ❌ **Gráficos avanzados:** Dashboard solo muestra pie chart, falta línea de tiempo de ingresos
- ❌ **Auditoría completa:** No se registra quién editó qué pago, solo que fue editado (`editado = true`)
- ❌ **Análisis de retención:** No hay métricas de alumnos dados de baja vs nuevos

### Gestión de Horarios (Fase 2)
- ❌ **Tabla `clases_horarios` vacía:** Existe en schema pero no hay interfaz para crear/editar horarios
- ❌ **Asignación de coach a clase:** Funcionalidad planeada pero no implementada
- ❌ **Límite de capacidad por clase:** No se controla si una clase ya está "llena"

### UI/UX Minor
- ❌ **Confirmación antes de editar pago:** No hay "¿Estás seguro?" — puede ser peligroso
- ❌ **Deshacer/Revertir pago:** Una vez editado, no hay botón "revertir a versión anterior"
- ❌ **Tooltips:** Los campos largos no tienen explicaciones (ej: "condición médica" podría necesitar ayuda contextual)
- ❌ **Validación de email:** No se verifica que el email sea válido (solo que no sea vacío)
- ❌ **Teléfono:** No hay validación de formato (ej: exactamente 10 dígitos)

### Testing
- ❌ **Tests unitarios:** Ninguno (funciones críticas como `calcularDiasRestantes` sin tests)
- ❌ **Tests de integración:** No hay validación automatizada del flujo de pago end-to-end
- ❌ **Tests de RLS:** No se verifica que las políticas de Supabase realmente bloquean accesos no autorizados

---

## ⚠️ QUÉ PREOCUPA (aunque funcione)

### Código Repetido / Mantenibilidad
- ⚠️ **Lógica de cálculo de vigencia duplicada:** `calcularDiasRestantes()` en `utils.js` hace lo mismo que la lógica en checkin.js — si cambia la regla, hay que actualizar en dos lugares
- ⚠️ **Manejo de modales repetido:** Cada página (pagos, checkin) tiene su propia lógica de abrir/cerrar modal — podría abstraerse en `utils.js`
- ⚠️ **Colores hardcodeados:** Los colores están en CSS + inline en JS (ej: `#4CAF50`, `var(--accent-color)`) — difícil cambiar la paleta globalmente
- ⚠️ **Inicialización de Supabase:** `supabaseClient.js` es corto pero no hay gestión de errores si las credenciales están mal

### Archivos Muy Largos / Monolíticos
- ⚠️ **`alumnos.js`:** Probablemente supera los 300 líneas con lógica de paginación + filtros + tabla — debería dividirse en:
  - `alumnos-lista.js` (paginación, filtros, renderizado de tabla)
  - `alumnos-formulario.js` (validación, alta)
  - `alumnos-servicios.js` (llamadas a Supabase)
- ⚠️ **`pagos.js`:** Maneja tanto el modal de nuevo pago como edición — son conceptos diferentes que podrían estar separados

### Código que No Entiendo / Podría Ser Más Claro
- ⚠️ **Cadena de transformación de planes en `normalizarTipoPlan()`:** ¿Por qué busca un concepto en un array? ¿Qué pasa si hay múltiples planes en un pago combinado? No está documentado.
- ⚠️ **Campo `esPrimerPago` en modal:** Se pasa como string en HTML (`value = esPrimerPago`) pero se usa como booleano — confuso, debería ser un atributo `data-` más claro
- ⚠️ **Variable global `alumnosDataCache`:** ¿Por qué está global? ¿Se sincroniza automáticamente? ¿Si cambio datos en otra pestaña, se actualiza? No está claro.
- ⚠️ **Lógica de `estadoLogico` en checkin.js:** Hay una cadena compleja:
  ```
  'sin-plan' → 'activo'/'vencido' según vigencia
  → luego chequea clase_disponible
  → genera color de borde diferente
  ```
  Es difícil seguir el flujo sin un diagrama.

### Validación y Seguridad
- ⚠️ **Sin validación de cantidad de caracteres:** Nombre, teléfono, email pueden tener longitudes extremas
- ⚠️ **Sin sanitización HTML:** Si un nombre de alumno incluye `<script>`, podría escapar (aunque Supabase no debería permitirlo, es una defensa más)
- ⚠️ **Sin rate limiting:** Alguien podría spamear pagos en bucle sin límite
- ⚠️ **Contrasenas débiles:** No se obliga mínimo de caracteres al crear usuarios (es Supabase Auth, pero hay que validar en backend)

### Performance
- ⚠️ **Cargar TODOS los alumnos en memoria (`alumnosDataCache`):** Si hay 500 alumnos, carga todo al iniciar. Debería ser paginado en servidor
- ⚠️ **Sin cache de sesión:** Cada navegación hacia dashboard/alumnos recarga todo desde Supabase (no hay localStorage de sesión)
- ⚠️ **Sin compresión de assets:** Archivos CSS/JS no están minificados (GitHub Pages no lo hace automáticamente)
- ⚠️ **SVG inline en HTML:** Los iconos de ojos/botones están hardcodeados en JavaScript — debería ser CSS/sprite o archivo externo

### Configuración e Instalación
- ⚠️ **Credenciales Supabase en el cliente:** `supabaseClient.js` tiene la URL y la clave de Supabase públicamente visible (es normal en SPA, pero las keys deberían ser "anon" solo, con RLS fuerte)
- ⚠️ **Sin archivo `.env.example`:** No hay guía de qué variables de entorno configurar
- ⚠️ **Sin instructions de deploy:** No está claro cómo desplegar a GitHub Pages

### Edge Cases No Cubiertos
- ⚠️ **¿Qué pasa si dos recepcionistas registran un pago al mismo tiempo?** La secuencia debería evitarlo, pero no hay testing
- ⚠️ **¿Qué pasa si se cancela la conexión a internet durante un pago?** ¿Se queda en estado inconsistente? No hay retry automático
- ⚠️ **¿Qué pasa si un alumno tiene dos vigencias solapadas?** (ej: pagó mensual, luego pagó otra mensual 15 días después) — reinicia la fecha, pero ¿se pierden los días restantes de la primera?
- ⚠️ **¿Qué pasa si un pago tiene 0 conceptos o monto 0?** No hay validación

### Documentación
- ⚠️ **Sin comentarios en código:** Las funciones complejas (ej: `procesarPago`, `calcularVigencia`) no tienen docstrings o comentarios explicativos
- ⚠️ **README.md es muy largo (dirigido a arquitecto):** No hay guía de uso para un usuario final (recepcionista)
- ⚠️ **Sin diagrama de flujo:** Cómo se conectan las pantallas (index → dashboard → alumnos → pagos → checkin) no está visualizado
- ⚠️ **Sin especificación de API:** Aunque es Supabase, no hay documentación de qué endpoints se llaman desde cada página

### Accesibilidad (A11y)
- ⚠️ **Sin etiquetas ARIA:** Los botones, modales y campos de entrada no tienen `aria-label` ni `role`
- ⚠️ **Sin navegación por teclado:** No se puede tabular entre campos
- ⚠️ **Contraste:** Algunos textos en gris (#a0a0a0) sobre fondo oscuro podrían no cumplir WCAG AA
- ⚠️ **Sin textos alternativos:** El logo en el navbar es una imagen sin `alt`

### Monitoreo y Debugging
- ⚠️ **Sin logs de auditoría en Supabase:** No se registra cada acción de usuario (quién, cuándo, qué cambió)
- ⚠️ **Sin error tracking:** Si algo falla en producción, nadie lo sabrá (Sentry, Rollbar, etc.)
- ⚠️ **Console.log() directo:** Los errores se imprimen en consola pero no se envían a ningún servidor

---

## 📊 Resumen de Estatus

| Área | % Completitud | Notas |
|---|---|---|
| **Autenticación** | 100% | ✅ Funcional y seguro |
| **Gestión de alumnos** | 90% | ✅ Alta + listado; falta edición/eliminación |
| **Gestión de pagos** | 85% | ✅ Registro + edición último pago; falta PDF/email |
| **Check-in** | 85% | ✅ Búsqueda + alerta; falta consumo de clase suelta manual |
| **Dashboard** | 70% | ✅ Resumen básico; falta reportes avanzados |
| **Base de datos** | 95% | ✅ Schema completo; falta triggers de auditoría |
| **Tests** | 0% | ❌ No hay tests |
| **Documentación** | 60% | ⚠️ README completo pero sin guía de usuario |
| **A11y** | 20% | ❌ Muy poco accesible |
| **Performance** | 65% | ⚠️ Funciona pero sin optimizaciones |

**Veredicto general:** El proyecto es **funcional para MVP** y cumple los objetivos de hoy (demo working end-to-end). Listo para una demo ante el cliente, pero necesita iteraciones en Fase 2 (email, reportes, edición avanzada).

---

## 🎯 Recomendaciones Inmediatas (Priority Order)

### Antes de producción
1. **Crear tests unitarios** para `calcularDiasRestantes()` y `calcularNuevaVigencia()` — funciones críticas
2. **Agregar confirmación de diálogo** antes de editar un pago ("¿Estás seguro?")
3. **Validar email y teléfono** (formato básico al menos)
4. **Documentar API Supabase** (qué se llama desde cada página)

### Fase 2 (Próximas iteraciones)
1. Implementar **envío de recibo por email** (Resend + Edge Function)
2. **Refactorizar alumnos.js** en módulos más pequeños
3. Agregar **edición y eliminación de alumnos**
4. **Panel de reportes** (exportar a CSV/PDF)
5. Mejorar **accesibilidad** (ARIA, teclado, contraste)

---

**Documento generado automáticamente para auditoría interna.**
