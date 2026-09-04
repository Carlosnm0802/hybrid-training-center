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
});

window.abrirModalPago = function(id, nombre, fechaHasta) {
    const modal = document.getElementById('modalPago');
    const msg = document.getElementById('pagoMsg');

    document.getElementById('formPago').reset();
    msg.style.display = 'none';

    document.getElementById('pagoAlumnoId').value = id;
    document.getElementById('pagoAlumnoNombre').textContent = 'Alumno: ' + nombre;

    const esPrimerPago = !fechaHasta || fechaHasta === '' || fechaHasta === 'null';
    document.getElementById('esPrimerPago').value = esPrimerPago;

    const divInscripcion = document.getElementById('containerInscripcion');
    divInscripcion.style.display = esPrimerPago ? 'block' : 'none';

    actualizarTotal();
    modal.classList.add('show');
};

window.editarUltimoPago = async function(alumnoId, nombreAlumno) {
    const msg = document.getElementById('editarPagoMsg');
    const modal = document.getElementById('modalEditarPago');

    msg.style.display = 'none';

    try {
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
};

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

function actualizarTotal() {
    const selectPlan = document.getElementById('pagoPlan');
    const esPrimerPago = document.getElementById('esPrimerPago').value === 'true';
    const checkInsc = document.getElementById('checkInscripcion');

    let total = 0;

    if (selectPlan.selectedIndex > 0) {
        const tipoPlan = selectPlan.value;
        const precioPlan = parseFloat(selectPlan.options[selectPlan.selectedIndex].getAttribute('data-precio'));
        total += precioPlan;

        if (esPrimerPago) {
            if (tipoPlan === 'mensual' || tipoPlan === 'combo') {
                checkInsc.checked = true;
                checkInsc.disabled = true;
            } else {
                checkInsc.disabled = false;
            }
        }
    }

    if (esPrimerPago && checkInsc.checked) {
        total += 150;
    }

    document.getElementById('pagoTotal').textContent = formatearMoneda(total);
}

function actualizarTotalEdicion() {
    const selectPlan = document.getElementById('editarPagoPlan');
    const checkInsc = document.getElementById('editarCheckInscripcion');

    let total = 0;

    if (selectPlan && selectPlan.selectedIndex > 0) {
        const precioPlan = parseFloat(selectPlan.options[selectPlan.selectedIndex].getAttribute('data-precio'));
        total += precioPlan;
    }

    if (checkInsc && checkInsc.checked) {
        total += 150;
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

async function procesarPago(e) {
    e.preventDefault();

    const btn = document.getElementById('btnProcesarPago');
    const msg = document.getElementById('pagoMsg');

    const alumnoId = document.getElementById('pagoAlumnoId').value;
    const esPrimerPago = document.getElementById('esPrimerPago').value === 'true';
    const selectPlan = document.getElementById('pagoPlan');
    const tipoPlan = selectPlan.value;
    const checkInsc = document.getElementById('checkInscripcion');

    const conceptos = construirConceptos(tipoPlan, esPrimerPago && checkInsc.checked);
    const total = calcularTotalConceptos(conceptos);

    btn.disabled = true;
    btn.textContent = 'Procesando...';
    msg.style.display = 'none';

    try {
        const { data: { session }, error: sessionError } = await supabaseClient.auth.getSession();
        if (sessionError || !session) throw new Error('No hay sesión activa para registrar el pago');
        const userId = session.user.id;

        const { data: nuevoFolio, error: pagoError } = await supabaseClient.rpc('crear_pago_htc', {
            p_alumno_id: alumnoId,
            p_conceptos: conceptos,
            p_monto_total: total,
            p_metodo_pago: 'efectivo',
            p_registrado_por: userId
        });

        if (pagoError) {
            throw new Error('No se pudo generar el folio seguro. Ejecuta el script SQL actualizado en Supabase y vuelve a intentar. Detalle: ' + pagoError.message);
        }

        await actualizarEstadoAlumnoPorPlan(alumnoId, tipoPlan, new Date());

        msg.style.display = 'block';
        msg.style.color = '#4CAF50';
        msg.textContent = `✅ Pago registrado. Folio: ${nuevoFolio}`;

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
        msg.textContent = '❌ Error al procesar: ' + err.message;
    } finally {
        btn.disabled = false;
        btn.textContent = 'Procesar Pago';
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
