let alumnosDataCache = [];
// Rol de la sesión: solo decide qué botones se ven (las RPC lo imponen igual).
let rolActual = null;
let currentPage = 1;
const pageSize = 10;

document.addEventListener('DOMContentLoaded', () => {
    if (!supabaseClient) return; // OPS-03: sitio sin base de datos (aviso en supabaseClient.js)
    const formAlta = document.getElementById('formAltaAlumno');
    if (formAlta) {
        formAlta.addEventListener('submit', registrarAlumno);
    }
    
    const filtroModalidad = document.getElementById('filtroModalidad');
    const filtroEstado = document.getElementById('filtroEstado');
    const filtroTexto = document.getElementById('filtroTexto');
    
    // Al filtrar, resetear a página 1
    if (filtroModalidad) filtroModalidad.addEventListener('change', () => { currentPage = 1; renderizarTabla(); });
    if (filtroEstado) filtroEstado.addEventListener('change', () => { currentPage = 1; renderizarTabla(); });
    if (filtroTexto) filtroTexto.addEventListener('input', () => { currentPage = 1; renderizarTabla(); });
    
    // Delegación: un listener para los botones de la tabla y otro para la
    // paginación (sin onclick inline).
    const tbody = document.getElementById('listaAlumnosBody');
    if (tbody) {
        tbody.addEventListener('click', (e) => {
            const boton = e.target.closest('button[data-accion]');
            if (!boton || !tbody.contains(boton)) return;

            const alumno = alumnosDataCache.find(a => String(a.id) === boton.dataset.id);
            if (!alumno) return;

            if (boton.dataset.accion === 'cobrar') {
                abrirModalPago(alumno.id, alumno.nombre_completo);
            } else if (boton.dataset.accion === 'editar-pago') {
                editarUltimoPago(alumno.id, alumno.nombre_completo);
            }
        });
    }

    const paginacion = document.getElementById('paginacionContainer');
    if (paginacion) {
        paginacion.addEventListener('click', (e) => {
            const boton = e.target.closest('button[data-accion]');
            if (!boton || !paginacion.contains(boton)) return;

            if (boton.dataset.accion === 'pagina-anterior') {
                cambiarPagina(currentPage - 1);
            } else if (boton.dataset.accion === 'pagina-siguiente') {
                cambiarPagina(currentPage + 1);
            }
        });
    }

    // Cargar alumnos inicialmente
    cargarAlumnos();
});

async function registrarAlumno(e) {
    e.preventDefault();
    
    const btn = document.getElementById('btnAlta');
    const msg = document.getElementById('altaMsg');
    
    const nombre = document.getElementById('nombre').value.trim();
    const telefono = normalizarTelefono(document.getElementById('telefono').value);
    const email = document.getElementById('email').value.trim();
    const modalidad = document.getElementById('modalidad').value;
    const condicion = document.getElementById('condicion').value.trim() || "Ninguna";
    const contacto_nombre = document.getElementById('contacto_emergencia').value.trim() || null;
    // Vacío sigue llegando como null; si no, se normaliza igual que el principal.
    const contactoTelTexto = document.getElementById('contacto_telefono').value.trim();
    const contacto_tel = contactoTelTexto ? normalizarTelefono(contactoTelTexto) : null;

    // La BD exige 10 dígitos (SEC-17); se avisa aquí para no mandar el insert.
    let errorTelefono = '';
    if (telefono.length !== 10) {
        errorTelefono = 'El teléfono debe tener 10 dígitos';
    } else if (contacto_tel !== null && contacto_tel.length !== 10) {
        errorTelefono = 'El teléfono de emergencia debe tener 10 dígitos';
    }
    if (errorTelefono) {
        msg.style.display = 'block';
        msg.style.color = 'var(--accent-color)';
        msg.textContent = '❌ ' + errorTelefono;
        return;
    }
    
    btn.disabled = true;
    btn.textContent = 'Guardando...';
    msg.style.display = 'none';
    
    try {
        // La fecha_vigencia_hasta y tipo_plan_actual quedarán en NULL automáticamente
        const { data, error } = await supabaseClient
            .from('alumnos')
            .insert([
                {
                    nombre_completo: nombre,
                    telefono: telefono,
                    email: email,
                    modalidad: modalidad,
                    condicion_medica: condicion,
                    contacto_emergencia_nombre: contacto_nombre,
                    contacto_emergencia_telefono: contacto_tel
                }
            ]);
            
        if (error) throw error;
        
        msg.style.display = 'block';
        msg.style.color = '#4CAF50'; // Verde de éxito
        msg.textContent = '✅ Alumno registrado exitosamente.';
        
        // Limpiar el formulario
        document.getElementById('formAltaAlumno').reset();
        
        // Redirigir al listado después de un segundo
        setTimeout(() => {
            window.location.href = 'alumnos.html';
        }, 1500);
        
    } catch (err) {
        console.error('Error al registrar alumno:', err);
        msg.style.display = 'block';
        msg.style.color = 'var(--accent-color)'; // Rojo de error
        msg.textContent = '❌ Error al guardar: ' + err.message;
    } finally {
        btn.disabled = false;
        btn.textContent = 'Registrar Alumno';
    }
}

async function cargarAlumnos() {
    const tbody = document.getElementById('listaAlumnosBody');
    if (!tbody) return;

    try {
        const [{ data, error }, rol] = await Promise.all([
            // SEC-24: solo lo que pinta la tabla. Nunca '*': traería al navegador la
            // condición médica y el contacto de emergencia.
            supabaseClient
                .from('alumnos')
                .select('id, nombre_completo, telefono, modalidad, tipo_plan_actual, fecha_vigencia_hasta, clase_disponible')
                .order('fecha_alta', { ascending: false }),
            obtenerMiRol()
        ]);

        if (error) throw error;
        alumnosDataCache = data || [];
        rolActual = rol;
        
        renderizarTabla();
    } catch (err) {
        console.error('Error al cargar alumnos:', err);
        tbody.innerHTML = '<tr><td colspan="6" class="text-center" style="color:var(--accent-color)">Error al cargar la lista.</td></tr>';
    }
}

function renderizarTabla() {
    const tbody = document.getElementById('listaAlumnosBody');
    if (!tbody) return;

    const modalidadSel = document.getElementById('filtroModalidad') ? document.getElementById('filtroModalidad').value : 'todos';
    const estadoSel = document.getElementById('filtroEstado') ? document.getElementById('filtroEstado').value : 'todos';
    const textoSel = document.getElementById('filtroTexto') ? document.getElementById('filtroTexto').value.toLowerCase().trim() : '';
    
    // 1. Filtrar los datos
    const filteredData = alumnosDataCache.filter(alumno => {
        const vigencia = calcularDiasRestantes(alumno.fecha_vigencia_hasta);
        
        // Determinar estado lógico
        let estadoLogico = 'sin-plan';
        if (vigencia.estado === 'Activo' || vigencia.estado === 'Vence hoy') estadoLogico = 'activo';
        if (vigencia.estado === 'Vencido') estadoLogico = 'vencido';

        // Evaluar condiciones
        if (textoSel !== '' && !alumno.nombre_completo.toLowerCase().includes(textoSel)) return false;
        if (modalidadSel !== 'todos' && alumno.modalidad !== modalidadSel) return false;
        if (estadoSel !== 'todos' && estadoLogico !== estadoSel) return false;
        
        // Guardar calculos para no repetirlos al pintar
        alumno._vigencia = vigencia;
        alumno._estadoLogico = estadoLogico;
        
        return true;
    });

    // 2. Paginar
    const totalPages = Math.ceil(filteredData.length / pageSize) || 1;
    if (currentPage > totalPages) currentPage = totalPages;
    
    const startIndex = (currentPage - 1) * pageSize;
    const paginatedData = filteredData.slice(startIndex, startIndex + pageSize);

    // 3. Renderizar tabla
    tbody.innerHTML = '';
    
    if (paginatedData.length === 0) {
        tbody.innerHTML = '<tr><td colspan="6" class="text-center text-muted">No se encontraron alumnos.</td></tr>';
        renderizarPaginacion(0, 1);
        return;
    }
    
    paginatedData.forEach(alumno => {
        const vigencia = alumno._vigencia;
        const estadoLogico = alumno._estadoLogico;
        const claseDisp = alumno.clase_disponible ? '<br><small class="text-accent" style="white-space: nowrap;">(+1 clase)</small>' : '';

        let badgeClass = 'sin-plan';
        if (estadoLogico === 'activo') badgeClass = 'activo';
        if (estadoLogico === 'vencido') badgeClass = 'vencido';

        // «Editar pago» solo para el admin (fila 11 de docs/permisos.md).
        const botonEditar = rolActual === 'admin'
            ? `<button type="button" class="btn-small" style="margin-top:0.4rem; background-color: #555;" data-accion="editar-pago" data-id="${escapeHtml(alumno.id)}">Editar pago</button>`
            : '';

        const tr = document.createElement('tr');
        tr.innerHTML = `
            <td><strong>${escapeHtml(alumno.nombre_completo)}</strong><br><small>${escapeHtml(alumno.telefono)}</small></td>
            <td style="text-transform: capitalize;">${escapeHtml(alumno.modalidad)}</td>
            <td style="text-transform: capitalize;">${escapeHtml(alumno.tipo_plan_actual || 'Ninguno')} ${claseDisp}</td>
            <td><span class="badge ${badgeClass}">${vigencia.estado}</span></td>
            <td>${vigencia.dias > 0 ? vigencia.dias + ' días' : '-'}</td>
            <td>
                <button type="button" class="btn-small" data-accion="cobrar" data-id="${escapeHtml(alumno.id)}">Cobrar</button>
                ${botonEditar}
            </td>
        `;
        tbody.appendChild(tr);
    });

    // 4. Renderizar controles de paginación
    renderizarPaginacion(filteredData.length, totalPages);
}

function renderizarPaginacion(totalItems, totalPages) {
    const container = document.getElementById('paginacionContainer');
    if (!container) return;
    
    if (totalItems === 0) {
        container.innerHTML = '';
        return;
    }

    container.innerHTML = `
        <button class="btn-small" style="background-color: var(--border-color); color: var(--text-color); cursor: ${currentPage === 1 ? 'not-allowed' : 'pointer'}; opacity: ${currentPage === 1 ? '0.5' : '1'};" data-accion="pagina-anterior" ${currentPage === 1 ? 'disabled' : ''}>Anterior</button>
        <span style="font-weight: bold; color: var(--text-color); font-size: 0.9rem;">Página ${currentPage} de ${totalPages} <span class="text-muted" style="font-weight: normal; font-size: 0.8rem;">(${totalItems} registros)</span></span>
        <button class="btn-small" style="background-color: var(--border-color); color: var(--text-color); cursor: ${currentPage === totalPages ? 'not-allowed' : 'pointer'}; opacity: ${currentPage === totalPages ? '0.5' : '1'};" data-accion="pagina-siguiente" ${currentPage === totalPages ? 'disabled' : ''}>Siguiente</button>
    `;
}

function cambiarPagina(newPage) {
    currentPage = newPage;
    renderizarTabla();
}
