document.addEventListener('DOMContentLoaded', () => {
    if (!supabaseClient) return; // OPS-03: sitio sin base de datos (aviso en supabaseClient.js)
    const modalPago = document.getElementById('modalPago');
    const modalEditar = document.getElementById('modalEditarPago');

    const closeBtnPago = document.getElementById('closeModalPago');
    const closeBtnEditar = document.getElementById('closeModalEditarPago');

    const formPago = document.getElementById('formPago');
    const formEditarPago = document.getElementById('formEditarPago');

    const selectPlan = document.getElementById('pagoPlan');
    const checkInsc = document.getElementById('checkInscripcion');

    const selectPlanEditar = document.getElementById('editarPagoPlan');
    const checkInscEditar = document.getElementById('editarCheckInscripcion');

    if (closeBtnPago) {
        closeBtnPago.onclick = () => modalPago.classList.remove('show');
    }

    if (closeBtnEditar) {
        closeBtnEditar.onclick = () => modalEditar.classList.remove('show');
    }

    window.addEventListener('click', (event) => {
        if (modalPago && event.target === modalPago) {
            modalPago.classList.remove('show');
        }

        if (modalEditar && event.target === modalEditar) {
            modalEditar.classList.remove('show');
        }
    });

    if (selectPlan) {
        selectPlan.addEventListener('change', actualizarTotal);
    }

    if (checkInsc) {
        checkInsc.addEventListener('change', actualizarTotal);
    }

    if (selectPlanEditar) {
        selectPlanEditar.addEventListener('change', vistaPreviaEdicion);
    }

    if (checkInscEditar) {
        checkInscEditar.addEventListener('change', vistaPreviaEdicion);
    }

    const btnConfirmarEdicion = document.getElementById('btnConfirmarEdicionPago');
    if (btnConfirmarEdicion) {
        btnConfirmarEdicion.addEventListener('click', guardarEdicionPago);
    }

    const btnVolverEdicion = document.getElementById('btnVolverEdicionPago');
    if (btnVolverEdicion) {
        btnVolverEdicion.addEventListener('click', mostrarCamposEdicion);
    }

    if (formPago) {
        formPago.addEventListener('submit', procesarPago);
    }

    if (formEditarPago) {
        formEditarPago.addEventListener('submit', revisarEdicionPago);
    }

    if (formPago || formEditarPago) {
        cargarPlanes().catch((err) => console.error('Error al cargar planes:', err));
    }
});

// ==========================================
// Planes (precios y nombres desde la tabla planes)
// ==========================================
// Los precios en pantalla son solo una vista previa: el monto real lo
// calcula crear_pago_htc_v2 en la BD.
let planesPorCodigo = {};
let planesPromesa = null;

function cargarPlanes() {
    if (!planesPromesa) {
        planesPromesa = (async () => {
            const { data, error } = await supabaseClient
                .from('planes')
                .select('codigo, nombre, tipo, precio, dias, activo');
            if (error) throw error;

            planesPorCodigo = {};
            (data || []).forEach((plan) => { planesPorCodigo[plan.codigo] = plan; });

            const planes = (data || [])
                .filter((plan) => plan.tipo === 'plan')
                .sort((a, b) => Number(a.precio) - Number(b.precio));

            // Cobro y edición: solo planes activos. Al editar un pago cuyo plan
            // ya se retiró, editarUltimoPago agrega esa opción.
            const activos = planes.filter((plan) => plan.activo);
            llenarSelectPlanes(document.getElementById('pagoPlan'), activos);
            llenarSelectPlanes(document.getElementById('editarPagoPlan'), activos);

            const inscripcion = planesPorCodigo.inscripcion;
            const precioInsc = document.getElementById('precioInscripcion');
            if (precioInsc && inscripcion) {
                precioInsc.textContent = formatearMoneda(inscripcion.precio);
            }
        })().catch((err) => {
            planesPromesa = null; // permite reintentar al abrir otra vez el modal
            throw err;
        });
    }
    return planesPromesa;
}

// Deja la primera opción («Elige un plan...») y agrega los planes con
// createElement + textContent (nada de innerHTML con datos de la BD).
function llenarSelectPlanes(select, planes) {
    if (!select) return;
    while (select.options.length > 1) {
        select.remove(1);
    }
    planes.forEach((plan) => {
        const option = document.createElement('option');
        option.value = plan.codigo;
        option.textContent = `${plan.nombre} (${formatearMoneda(plan.precio)})`;
        select.appendChild(option);
    });
}

// Evita que la respuesta tardía de un alumno anterior pise el modal.
let aperturaModalPago = 0;

async function abrirModalPago(id, nombre) {
    const apertura = ++aperturaModalPago;
    const modal = document.getElementById('modalPago');
    const msg = document.getElementById('pagoMsg');
    const btn = document.getElementById('btnProcesarPago');
    const checkInsc = document.getElementById('checkInscripcion');
    const nota = document.getElementById('notaInscripcion');

    document.getElementById('formPago').reset();
    msg.style.display = 'none';
    btn.disabled = true;
    checkInsc.checked = false;
    checkInsc.disabled = true;
    nota.textContent = 'Cargando...';

    document.getElementById('pagoAlumnoId').value = id;
    document.getElementById('pagoAlumnoNombre').textContent = 'Alumno: ' + nombre;

    actualizarTotal();
    modal.classList.add('show');

    try {
        await cargarPlanes();

        const { data: requiere, error } = await supabaseClient
            .rpc('requiere_inscripcion', { p_alumno_id: id });
        if (error) throw error;
        if (apertura !== aperturaModalPago) return;

        if (requiere) {
            checkInsc.checked = true;
            checkInsc.disabled = false;
            nota.textContent = 'Primer pago: incluye inscripción. Puedes desmarcarla.';
        } else {
            checkInsc.checked = false;
            checkInsc.disabled = true;
            nota.textContent = 'Este alumno ya pagó inscripción.';
        }

        btn.disabled = false;
        actualizarTotal();
    } catch (err) {
        if (apertura !== aperturaModalPago) return;
        console.error('Error al preparar el cobro:', err);
        nota.textContent = '';
        msg.style.display = 'block';
        msg.style.color = 'var(--accent-color)';
        msg.textContent = '❌ No se pudo preparar el cobro: ' + err.message;
    }
}

// ==========================================
// Editar el último pago (solo admin; SEC-12)
// ==========================================
// La pantalla solo arma la petición y una vista previa. Conceptos, monto,
// vigencia y bitácora los decide editar_pago_htc en la BD.
let pagoEnEdicion = null;
// Cierre diferido tras guardar: se cancela si se abre otra edición antes.
let cierreEdicionTimer = null;

function esConceptoInscripcion(item) {
    if (!item || !item.concepto) return false;
    const concepto = String(item.concepto).toLowerCase();
    return concepto === 'inscripción' || concepto === 'inscripcion';
}

// Mismo orden que la RPC: fecha_pago desc, length(folio) desc, folio desc.
function compararPagosRecientes(a, b) {
    const fa = a.fecha_pago ? Date.parse(a.fecha_pago) : -Infinity;
    const fb = b.fecha_pago ? Date.parse(b.fecha_pago) : -Infinity;
    if (fa !== fb) return fb - fa;
    if (a.folio.length !== b.folio.length) return b.folio.length - a.folio.length;
    return a.folio < b.folio ? 1 : a.folio > b.folio ? -1 : 0;
}

function nombrePlan(codigo) {
    const plan = planesPorCodigo[codigo];
    return plan ? plan.nombre : codigo;
}

function formatearFechaMx(valor) {
    if (!valor) return 'sin fecha';
    return new Date(valor).toLocaleString('es-MX', {
        timeZone: 'America/Mexico_City', dateStyle: 'long', timeStyle: 'short'
    });
}

function mostrarCamposEdicion() {
    document.getElementById('editarPagoCampos').style.display = 'block';
    document.getElementById('editarPagoConfirmacion').style.display = 'none';
    document.getElementById('editarPagoMsg').style.display = 'none';
}

function mostrarMensajeEdicion(texto, esError) {
    const msg = document.getElementById('editarPagoMsg');
    msg.style.display = 'block';
    msg.style.color = esError ? 'var(--accent-color)' : '#4CAF50';
    msg.textContent = texto;
}

async function editarUltimoPago(alumnoId, nombreAlumno) {
    const modal = document.getElementById('modalEditarPago');
    pagoEnEdicion = null;
    clearTimeout(cierreEdicionTimer);

    try {
        // Las opciones del select salen de planes: deben estar antes de elegir.
        await cargarPlanes();

        const { data, error } = await supabaseClient
            .from('pagos')
            .select('id, folio, fecha_pago, conceptos, monto_total')
            .eq('alumno_id', alumnoId);

        if (error) throw error;

        if (!data || data.length === 0) {
            alert('Este alumno todavía no tiene pagos registrados.');
            return;
        }

        const pagos = data.slice().sort(compararPagosRecientes);
        const pago = pagos[0];
        const conceptos = pago.conceptos || [];
        const conceptoPlan = conceptos.find((item) => item && item.concepto && !esConceptoInscripcion(item));
        const conceptoInsc = conceptos.find(esConceptoInscripcion);
        const planActual = normalizarTipoPlan(conceptos);

        pagoEnEdicion = {
            id: pago.id,
            folio: pago.folio,
            alumnoId: alumnoId,
            plan: planActual,
            montoPlan: conceptoPlan ? Number(conceptoPlan.monto || 0) : 0,
            teniaInscripcion: Boolean(conceptoInsc),
            montoInscripcion: conceptoInsc ? Number(conceptoInsc.monto || 0) : 0,
            montoTotal: Number(pago.monto_total || 0),
            esPrimerPago: pagos.length === 1,
            // Pagos anteriores a SEC-11 no guardan la vigencia que dieron.
            tieneFoto: Boolean(conceptoPlan && conceptoPlan.vigencia)
        };

        const form = document.getElementById('formEditarPago');
        form.reset();
        mostrarCamposEdicion();
        document.getElementById('editarPagoResumen').textContent = '';
        document.getElementById('editarPagoId').value = pago.id;
        document.getElementById('editarAlumnoId').value = alumnoId;
        document.getElementById('editarPagoAlumnoNombre').textContent = 'Alumno: ' + nombreAlumno;
        document.getElementById('editarPagoFolio').textContent = 'Folio: ' + pago.folio;
        document.getElementById('editarPagoFecha').textContent = 'Fecha: ' + formatearFechaMx(pago.fecha_pago);

        // Plan: si el del pago ya no está activo, se agrega su opción.
        const selectPlan = document.getElementById('editarPagoPlan');
        [...selectPlan.querySelectorAll('option[data-inactivo]')].forEach((o) => o.remove());
        if (planActual && ![...selectPlan.options].some((o) => o.value === planActual)) {
            const option = document.createElement('option');
            option.value = planActual;
            option.dataset.inactivo = 'true';
            option.textContent = nombrePlan(planActual) + ' (inactivo)';
            selectPlan.appendChild(option);
        }
        selectPlan.value = planActual || '';

        const notaPlan = document.getElementById('notaEditarPlan');
        if (pagoEnEdicion.tieneFoto) {
            selectPlan.disabled = false;
            notaPlan.textContent = '';
        } else {
            selectPlan.disabled = true;
            notaPlan.textContent = 'Pago anterior a la nueva versión: solo se puede cambiar la inscripción.';
        }

        // Inscripción: solo en el primer pago; si ya estaba, se puede quitar.
        const checkInsc = document.getElementById('editarCheckInscripcion');
        const notaInsc = document.getElementById('notaEditarInscripcion');
        checkInsc.checked = pagoEnEdicion.teniaInscripcion;
        if (pagoEnEdicion.esPrimerPago || pagoEnEdicion.teniaInscripcion) {
            checkInsc.disabled = false;
            notaInsc.textContent = pagoEnEdicion.esPrimerPago
                ? 'Es el primer pago del alumno.'
                : 'La inscripción solo puede ir en el primer pago: aquí solo se puede quitar.';
        } else {
            checkInsc.disabled = true;
            notaInsc.textContent = 'La inscripción solo puede ir en el primer pago.';
        }

        vistaPreviaEdicion();
        modal.classList.add('show');
    } catch (err) {
        console.error('Error al abrir editor de pagos:', err);
        alert('No se pudo cargar el último pago para edición: ' + err.message);
    }
}

// Lo que se va a pedir, con la misma regla de montos que editar_pago_htc:
// un concepto que no cambia conserva su monto; uno nuevo toma el precio de planes.
function edicionPropuesta() {
    if (!pagoEnEdicion) return null;
    const plan = document.getElementById('editarPagoPlan').value;
    const inscripcion = document.getElementById('editarCheckInscripcion').checked;

    let montoPlan;
    if (plan === pagoEnEdicion.plan) {
        montoPlan = pagoEnEdicion.montoPlan;
    } else {
        const p = planesPorCodigo[plan];
        montoPlan = p ? Number(p.precio) : 0;
    }

    let montoInsc = 0;
    if (inscripcion) {
        if (pagoEnEdicion.teniaInscripcion) {
            montoInsc = pagoEnEdicion.montoInscripcion;
        } else {
            const p = planesPorCodigo.inscripcion;
            montoInsc = p ? Number(p.precio) : 0;
        }
    }

    return { plan, inscripcion, total: montoPlan + montoInsc };
}

function vistaPreviaEdicion() {
    const propuesta = edicionPropuesta();
    document.getElementById('editarPagoTotal').textContent = formatearMoneda(propuesta ? propuesta.total : 0);
}

// Paso 1: validar y mostrar «antes → después». No llama a la BD.
function revisarEdicionPago(e) {
    e.preventDefault();
    const propuesta = edicionPropuesta();
    if (!propuesta) return;

    const motivo = document.getElementById('editarPagoMotivo').value;
    if (motivo.replace(/\s/g, '').length < 5) {
        mostrarMensajeEdicion('❌ Escribe el motivo de la corrección (mínimo 5 caracteres sin contar espacios).', true);
        return;
    }
    if (!propuesta.plan) {
        mostrarMensajeEdicion('❌ Elige un plan.', true);
        return;
    }
    if (propuesta.plan === pagoEnEdicion.plan && propuesta.inscripcion === pagoEnEdicion.teniaInscripcion) {
        mostrarMensajeEdicion('❌ No hay cambios que guardar.', true);
        return;
    }

    const antesDespues = (antes, despues) => (antes === despues ? antes + ' (sin cambio)' : antes + ' → ' + despues);
    const lineas = [
        ['Plan', antesDespues(nombrePlan(pagoEnEdicion.plan), nombrePlan(propuesta.plan))],
        ['Inscripción', antesDespues(pagoEnEdicion.teniaInscripcion ? 'Sí' : 'No', propuesta.inscripcion ? 'Sí' : 'No')],
        ['Monto', formatearMoneda(pagoEnEdicion.montoTotal) + ' → ' + formatearMoneda(propuesta.total) + ' (estimado)'],
        ['Motivo', motivo.trim()]
    ];
    const lista = document.getElementById('editarPagoResumen');
    lista.textContent = '';
    lineas.forEach(([etiqueta, valor]) => {
        const li = document.createElement('li');
        const b = document.createElement('strong');
        b.textContent = etiqueta + ': ';
        li.appendChild(b);
        li.appendChild(document.createTextNode(valor));
        lista.appendChild(li);
    });

    document.getElementById('editarPagoMsg').style.display = 'none';
    document.getElementById('editarPagoCampos').style.display = 'none';
    document.getElementById('editarPagoConfirmacion').style.display = 'block';
    document.getElementById('btnConfirmarEdicionPago').disabled = false;
    document.getElementById('btnVolverEdicionPago').disabled = false;
}

// Paso 2: solo la RPC. Después se muestra lo que dejó la BD.
async function guardarEdicionPago() {
    const propuesta = edicionPropuesta();
    if (!propuesta) return;

    const btn = document.getElementById('btnConfirmarEdicionPago');
    const btnVolver = document.getElementById('btnVolverEdicionPago');
    btn.disabled = true;
    btnVolver.disabled = true;
    btn.textContent = 'Guardando...';
    document.getElementById('editarPagoMsg').style.display = 'none';

    let guardado = false;
    try {
        const { data: folio, error } = await supabaseClient.rpc('editar_pago_htc', {
            p_pago_id: pagoEnEdicion.id,
            p_plan: propuesta.plan,
            p_incluir_inscripcion: propuesta.inscripcion,
            p_motivo: document.getElementById('editarPagoMotivo').value
        });
        if (error) throw error;
        guardado = true;

        const [{ data: pago }, { data: alumno }] = await Promise.all([
            supabaseClient.from('pagos').select('monto_total').eq('id', pagoEnEdicion.id).single(),
            supabaseClient.from('alumnos')
                .select('fecha_vigencia_hasta, tipo_plan_actual, clase_disponible')
                .eq('id', pagoEnEdicion.alumnoId).single()
        ]);

        let vigencia = 'sin vigencia';
        if (alumno && alumno.fecha_vigencia_hasta) {
            vigencia = 'hasta ' + alumno.fecha_vigencia_hasta;
        }
        if (alumno && alumno.clase_disponible) {
            vigencia += ' (+1 clase disponible)';
        }

        mostrarMensajeEdicion(
            '✅ Pago ' + folio + ' editado. Monto: ' + formatearMoneda(pago ? pago.monto_total : 0) +
            '. Vigencia: ' + vigencia + '.', false);

        if (typeof cargarAlumnos === 'function') {
            cargarAlumnos();
        }

        cierreEdicionTimer = setTimeout(() => {
            document.getElementById('modalEditarPago').classList.remove('show');
        }, 2500);
    } catch (err) {
        console.error('Error editando pago:', err);
        mostrarMensajeEdicion('❌ ' + err.message, true);
    } finally {
        btn.textContent = 'Confirmar y guardar';
        // Tras guardar queda deshabilitado (evita un doble envío); si hubo
        // error se puede reintentar o volver.
        btn.disabled = guardado;
        btnVolver.disabled = guardado;
    }
}

// Vista previa: precio del plan + inscripción, de la tabla planes.
function actualizarTotal() {
    const selectPlan = document.getElementById('pagoPlan');
    const checkInsc = document.getElementById('checkInscripcion');

    let total = 0;

    const plan = planesPorCodigo[selectPlan.value];
    if (plan) {
        total += Number(plan.precio);
    }

    const inscripcion = planesPorCodigo.inscripcion;
    if (checkInsc.checked && !checkInsc.disabled && inscripcion) {
        total += Number(inscripcion.precio);
    }

    document.getElementById('pagoTotal').textContent = formatearMoneda(total);
}

// El cobro es solo la RPC: monto, folio, usuario y vigencia se calculan en SQL.
async function procesarPago(e) {
    e.preventDefault();

    const btn = document.getElementById('btnProcesarPago');
    const msg = document.getElementById('pagoMsg');

    const alumnoId = document.getElementById('pagoAlumnoId').value;
    const tipoPlan = document.getElementById('pagoPlan').value;
    const checkInsc = document.getElementById('checkInscripcion');

    btn.disabled = true;
    btn.textContent = 'Procesando...';
    msg.style.display = 'none';

    let cobrado = false;
    try {
        const { data: nuevoFolio, error } = await supabaseClient.rpc('crear_pago_htc_v2', {
            p_alumno_id: alumnoId,
            p_plan: tipoPlan,
            p_incluir_inscripcion: checkInsc.checked && !checkInsc.disabled
        });

        if (error) throw error;
        cobrado = true;

        msg.style.display = 'block';
        msg.style.color = '#4CAF50';
        msg.textContent = '✅ Pago registrado. Folio: ' + nuevoFolio;

        if (typeof cargarAlumnos === 'function') {
            cargarAlumnos();
        }

        setTimeout(() => {
            document.getElementById('modalPago').classList.remove('show');
        }, 2000);
    } catch (err) {
        console.error('Error al procesar pago:', err);
        msg.style.display = 'block';
        msg.style.color = 'var(--accent-color)';
        msg.textContent = '❌ ' + err.message;
    } finally {
        btn.textContent = 'Procesar Pago';
        // Tras un cobro exitoso el botón queda deshabilitado: evita un doble cobro
        // mientras el modal se cierra.
        btn.disabled = cobrado;
    }
}

