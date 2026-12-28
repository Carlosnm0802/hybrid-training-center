let debounceTimer;

// Alumnos de la última búsqueda, por id: { alumno, requierePago }.
// Los botones solo llevan data-id; los datos se toman de aquí.
let alumnosPorId = new Map();

// Candado contra el doble clic: un check-in a la vez.
let checkinEnCurso = false;

document.addEventListener('DOMContentLoaded', () => {
    if (!supabaseClient) return; // OPS-03: sitio sin base de datos (aviso en supabaseClient.js)
    // Delegación: un solo listener para los botones que se pintan en resultados
    // (sin onclick inline).
    const resultados = document.getElementById('resultadosCheckin');
    if (resultados) {
        resultados.addEventListener('click', (e) => {
            const boton = e.target.closest('button[data-accion]');
            if (!boton || !resultados.contains(boton)) return;

            const accion = boton.dataset.accion;
            if (accion === 'checkin' || accion === 'checkin-sin-pago') {
                registrarCheckin(boton.dataset.id, accion === 'checkin-sin-pago', boton);
            } else if (accion === 'siguiente') {
                const buscador = document.getElementById('buscadorCheckin');
                buscador.value = '';
                resultados.innerHTML = '';
                buscador.focus();
            }
        });
    }


    const buscador = document.getElementById('buscadorCheckin');
    if (buscador) {
        buscador.addEventListener('input', (e) => {
            clearTimeout(debounceTimer);
            debounceTimer = setTimeout(() => buscarAlumnos(e.target.value), 300);
        });
        // Foco inicial
        buscador.focus();
    }
    
    // Cargar historial al iniciar
    cargarUltimosCheckins();
});

async function buscarAlumnos(texto) {
    const contenedor = document.getElementById('resultadosCheckin');
    if (!texto || texto.trim().length < 2) {
        contenedor.innerHTML = '';
        return;
    }
    
    try {
        // Buscar por nombre de forma insensible a mayúsculas; los dados de baja no salen.
        const [{ data, error }, rol] = await Promise.all([
            supabaseClient
                .from('alumnos')
                .select('id, nombre_completo, modalidad, tipo_plan_actual, fecha_vigencia_hasta, clase_disponible')
                .eq('activo', true)
                .ilike('nombre_completo', `%${texto.trim()}%`)
                .limit(5),
            obtenerMiRol()
        ]);
            
        if (error) throw error;

        // Solo es para no mostrar un botón que siempre falla: la RPC lo impone.
        const puedeForzar = rol === 'admin' || rol === 'recepcion';
        
        if (data.length === 0) {
            contenedor.innerHTML = '<p class="text-muted text-center">No se encontraron alumnos con ese nombre.</p>';
            return;
        }
        
        let html = '';
        const nuevosAlumnos = new Map();
        data.forEach(alumno => {
            // Solo pinta la tarjeta; quien decide si entra es la BD (registrar_checkin).
            const vigencia = calcularDiasRestantes(alumno.fecha_vigencia_hasta);
            const tieneClase = alumno.clase_disponible;
            const vigente = vigencia.estado === 'Activo' || vigencia.estado === 'Vence hoy';
            const requierePago = !vigente && !tieneClase;
            
            let colorBorde = 'var(--border-color)';
            let alertaTxt = '';
            
            if (requierePago) {
                colorBorde = 'var(--accent-color)'; // Rojo alerta
                alertaTxt = '<div style="color: var(--accent-color); font-weight: bold; margin-bottom: 0.5rem; display: flex; align-items: center; gap: 0.5rem;">⚠️ REQUIERE PAGO</div>';
            } else if (!vigente) {
                colorBorde = '#4CAF50'; // Verde (usará su clase suelta)
                alertaTxt = '<div style="color: #4CAF50; font-weight: bold; margin-bottom: 0.5rem;">🎫 Tiene 1 clase suelta pagada</div>';
            } else {
                colorBorde = '#4CAF50'; // Verde (vigente)
                alertaTxt = '<div style="color: #4CAF50; font-weight: bold; margin-bottom: 0.5rem;">✅ Plan Vigente (' + vigencia.dias + ' días rest.)</div>';
            }

            nuevosAlumnos.set(String(alumno.id), { alumno, requierePago });

            const id = escapeHtml(alumno.id);
            const botonSinPago = requierePago && puedeForzar
                ? `<button type="button" class="btn" style="padding: 0.5rem 1rem; background-color: var(--accent-color);" data-accion="checkin-sin-pago" data-id="${id}">Dar acceso sin pago</button>`
                : '';

            html += `
                <div data-tarjeta="${id}" style="border: 2px solid ${colorBorde}; padding: 1rem; border-radius: 8px; margin-bottom: 1rem; background-color: rgba(255,255,255,0.02);">
                    ${alertaTxt}
                    <div style="display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 1rem;">
                        <div>
                            <h3 style="margin:0;">${escapeHtml(alumno.nombre_completo)}</h3>
                            <p class="text-muted" style="margin:0; text-transform: capitalize;">Modalidad: ${escapeHtml(alumno.modalidad)}</p>
                        </div>
                        <div style="display: flex; gap: 0.5rem; flex-wrap: wrap;">
                            <button type="button" class="btn" style="padding: 0.5rem 2rem;" data-accion="checkin" data-id="${id}">Dar Acceso</button>
                            ${botonSinPago}
                        </div>
                    </div>
                    <p data-aviso style="display:none; color: var(--accent-color); font-weight: bold; margin: 0.75rem 0 0;"></p>
                </div>
            `;
        });

        alumnosPorId = nuevosAlumnos;
        contenedor.innerHTML = html;
        
    } catch (err) {
        console.error('Error buscando:', err);
    }
}

// Solo llama a la RPC: la BD decide si entra (vigencia, clase o sin pago),
// gasta la clase y guarda registrado_por = auth.uid(), todo en una transacción.
async function registrarCheckin(alumnoId, forzar, boton) {
    if (checkinEnCurso) return;
    const item = alumnosPorId.get(String(alumnoId));
    const tarjeta = boton.closest('[data-tarjeta]');
    if (!item || !tarjeta) return;

    const botones = tarjeta.querySelectorAll('button[data-accion]');
    const aviso = tarjeta.querySelector('[data-aviso]');
    const textoOriginal = boton.textContent;

    checkinEnCurso = true;
    botones.forEach(b => { b.disabled = true; });
    boton.textContent = 'Registrando...';
    aviso.style.display = 'none';

    try {
        const { data, error } = await supabaseClient.rpc('registrar_checkin', {
            p_alumno_id: alumnoId,
            p_forzar: forzar
        });
        if (error) throw error;

        mostrarAccesoConcedido(item.alumno.nombre_completo, data);
        cargarUltimosCheckins();
    } catch (err) {
        console.error('Error checkin:', err);
        aviso.textContent = '❌ ' + err.message;
        aviso.style.display = 'block';
        boton.textContent = textoOriginal;
        botones.forEach(b => { b.disabled = false; });
    } finally {
        checkinEnCurso = false;
    }
}

function mostrarAccesoConcedido(nombre, resultado) {
    const contenedor = document.getElementById('resultadosCheckin');
    const sinPago = resultado && resultado.uso === 'sin_pago';
    const color = sinPago ? 'var(--accent-color)' : '#4CAF50';

    let detalle = '';
    if (resultado && resultado.uso === 'vigencia') {
        detalle = `Entró con su vigencia (hasta ${resultado.fecha_vigencia_hasta}).`;
    } else if (resultado && resultado.uso === 'clase') {
        detalle = 'Usó su clase suelta.';
    } else if (sinPago) {
        detalle = '⚠️ Acceso sin pago registrado con alerta.';
    }

    const caja = document.createElement('div');
    caja.style.cssText = `text-align: center; padding: 2rem; border-radius: 8px; border: 2px solid ${color};`;

    const titulo = document.createElement('h2');
    titulo.style.cssText = `color: ${color}; margin-bottom: 0.5rem;`;
    titulo.textContent = '✅ ¡Acceso Concedido!';

    const texto = document.createElement('p');
    texto.style.cssText = 'font-size: 1.1rem; margin-bottom: 0.5rem;';
    texto.append('Se ha registrado la asistencia de ');
    const fuerte = document.createElement('strong');
    fuerte.textContent = nombre;
    texto.append(fuerte, '.');

    const nota = document.createElement('p');
    nota.dataset.resultado = resultado ? resultado.uso : '';
    nota.style.cssText = 'margin-bottom: 1rem;';
    nota.textContent = detalle;

    const siguiente = document.createElement('button');
    siguiente.type = 'button';
    siguiente.className = 'btn';
    siguiente.dataset.accion = 'siguiente';
    siguiente.textContent = 'Siguiente Alumno';

    caja.append(titulo, texto, nota, siguiente);
    contenedor.replaceChildren(caja);
}

async function cargarUltimosCheckins() {
    const tbody = document.getElementById('listaCheckinsBody');
    if (!tbody) return;
    
    try {
        const { data, error } = await supabaseClient
            .from('checkins')
            .select(`
                fecha_hora,
                alumnos ( nombre_completo, modalidad )
            `)
            .order('fecha_hora', { ascending: false })
            .limit(10);
            
        if (error) throw error;
        
        if (data.length === 0) {
            tbody.innerHTML = '<tr><td colspan="3" class="text-center text-muted">No hay accesos recientes.</td></tr>';
            return;
        }
        
        let html = '';
        data.forEach(chk => {
            const date = new Date(chk.fecha_hora);
            const horaStr = date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
            const fechaStr = date.toLocaleDateString();
            
            const nombre = chk.alumnos ? chk.alumnos.nombre_completo : 'Desconocido';
            const modalidad = chk.alumnos && chk.alumnos.modalidad ? chk.alumnos.modalidad : 'N/A';
            
            html += `
                <tr>
                    <td><strong>${escapeHtml(nombre)}</strong></td>
                    <td style="text-transform: capitalize;">${escapeHtml(modalidad)}</td>
                    <td>${fechaStr} ${horaStr}</td>
                </tr>
            `;
        });
        
        tbody.innerHTML = html;
        
    } catch (err) {
        console.error("Error al cargar check-ins", err);
        tbody.innerHTML = '<tr><td colspan="3" class="text-center" style="color:var(--accent-color);">Error al cargar historial.</td></tr>';
    }
}
