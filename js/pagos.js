document.addEventListener('DOMContentLoaded', () => {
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
        selectPlanEditar.addEventListener('change', actualizarTotalEdicion);
    }

    if (checkInscEditar) {
        checkInscEditar.addEventListener('change', actualizarTotalEdicion);
    }

    if (formPago) {
        formPago.addEventListener('submit', procesarPago);
    }

    if (formEditarPago) {
        formEditarPago.addEventListener('submit', guardarEdicionPago);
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

            // Cobro: solo planes activos. Edición: todos, para poder abrir
            // un pago viejo de un plan que ya se retiró.
            llenarSelectPlanes(document.getElementById('pagoPlan'), planes.filter((plan) => plan.activo));
            llenarSelectPlanes(document.getElementById('editarPagoPlan'), planes);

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

async function editarUltimoPago(alumnoId, nombreAlumno) {
    const msg = document.getElementById('editarPagoMsg');
    const modal = document.getElementById('modalEditarPago');

    msg.style.display = 'none';

    try {
        // Las opciones del select salen de planes: deben estar antes de elegir.
        await cargarPlanes();

        const { data, error } = await supabaseClient
            .from('pagos')
            .select('id, folio, fecha_pago, conceptos')
            .eq('alumno_id', alumnoId)
            .order('fecha_pago', { ascending: false })
            .limit(1);

        if (error) throw error;

        if (!data || data.length === 0) {
            alert('Este alumno todavia no tiene pagos registrados.');
            return;
        }

        const pago = data[0];
        const planActual = normalizarTipoPlan(pago.conceptos);
        const tieneInscripcion = (pago.conceptos || []).some((item) => {
            if (!item || !item.concepto) return false;
            return String(item.concepto).toLowerCase() === 'inscripción' || String(item.concepto).toLowerCase() === 'inscripcion';
        });

        document.getElementById('formEditarPago').reset();
        document.getElementById('editarPagoId').value = pago.id;
        document.getElementById('editarAlumnoId').value = alumnoId;
        document.getElementById('editarFechaPago').value = pago.fecha_pago;

        document.getElementById('editarPagoAlumnoNombre').textContent = 'Alumno: ' + nombreAlumno;
        document.getElementById('editarPagoFolio').textContent = 'Folio: ' + pago.folio;

        const selectPlanEditar = document.getElementById('editarPagoPlan');
        const checkInscEditar = document.getElementById('editarCheckInscripcion');

        if (planActual) {
            selectPlanEditar.value = planActual;
        }

        checkInscEditar.checked = tieneInscripcion;

        actualizarTotalEdicion();
        modal.classList.add('show');
    } catch (err) {
        console.error('Error al abrir editor de pagos:', err);
        alert('No se pudo cargar el ultimo pago para edicion.');
    }
}

function construirConceptos(tipoPlan, incluirInscripcion) {
    const conceptos = [];

    if (incluirInscripcion) {
        conceptos.push({ concepto: 'Inscripción', monto: 150 });
    }

    const precios = {
        clase: 50,
        semana: 150,
        mensual: 450,
        combo: 500
    };

    conceptos.push({ concepto: tipoPlan, monto: precios[tipoPlan] });
    return conceptos;
}

function calcularTotalConceptos(conceptos) {
    return conceptos.reduce((acc, item) => acc + Number(item.monto || 0), 0);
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

// Hasta SEC-11/12 la edición guarda lo que arma construirConceptos: la vista
// previa usa lo mismo para que coincida con lo que se guarda.
function actualizarTotalEdicion() {
    const selectPlan = document.getElementById('editarPagoPlan');
    const checkInsc = document.getElementById('editarCheckInscripcion');

    let total = 0;

    if (selectPlan && selectPlan.value) {
        total = calcularTotalConceptos(construirConceptos(selectPlan.value, checkInsc && checkInsc.checked));
    }

    document.getElementById('editarPagoTotal').textContent = formatearMoneda(total);
}

async function actualizarEstadoAlumnoPorPlan(alumnoId, tipoPlan, fechaBase = new Date()) {
    const nuevaVigencia = calcularNuevaVigencia(tipoPlan, fechaBase);

    const updateData = {
        tipo_plan_actual: tipoPlan
    };

    if (tipoPlan === 'clase') {
        updateData.clase_disponible = true;
        updateData.fecha_vigencia_hasta = null;
    } else {
        updateData.clase_disponible = false;
        updateData.fecha_vigencia_hasta = nuevaVigencia;
    }

    const { error } = await supabaseClient
        .from('alumnos')
        .update(updateData)
        .eq('id', alumnoId);

    if (error) throw error;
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

async function guardarEdicionPago(e) {
    e.preventDefault();

    const btn = document.getElementById('btnGuardarEdicionPago');
    const msg = document.getElementById('editarPagoMsg');

    const pagoId = document.getElementById('editarPagoId').value;
    const alumnoId = document.getElementById('editarAlumnoId').value;
    const fechaPago = document.getElementById('editarFechaPago').value;

    const tipoPlan = document.getElementById('editarPagoPlan').value;
    const incluirInscripcion = document.getElementById('editarCheckInscripcion').checked;

    const conceptos = construirConceptos(tipoPlan, incluirInscripcion);
    const total = calcularTotalConceptos(conceptos);

    btn.disabled = true;
    btn.textContent = 'Guardando...';
    msg.style.display = 'none';

    try {
        const { error: updatePagoError } = await supabaseClient
            .from('pagos')
            .update({
                conceptos: conceptos,
                monto_total: total,
                editado: true
            })
            .eq('id', pagoId);

        if (updatePagoError) throw updatePagoError;

        await actualizarEstadoAlumnoPorPlan(alumnoId, tipoPlan, fechaPago ? new Date(fechaPago) : new Date());

        msg.style.display = 'block';
        msg.style.color = '#4CAF50';
        msg.textContent = '✅ Pago editado correctamente.';

        if (typeof cargarAlumnos === 'function') {
            cargarAlumnos();
        }

        setTimeout(() => {
            document.getElementById('modalEditarPago').classList.remove('show');
        }, 1800);
    } catch (err) {
        console.error('Error editando pago:', err);
        msg.style.display = 'block';
        msg.style.color = 'var(--accent-color)';
        msg.textContent = '❌ Error al editar: ' + err.message;
    } finally {
        btn.disabled = false;
        btn.textContent = 'Guardar Cambios';
    }
}
