// Funciones compartidas

// Escapa un valor para insertarlo como texto en HTML (innerHTML o template
// literal), o dentro de un atributo entre comillas (dobles o simples).
// - null/undefined -> '' (no se muestra "null" en pantalla).
// - & va primero: si fuera después, volvería a escapar los & de &lt;, &gt;...
// - No sirve para meter datos en <script>, en atributos on* (onclick...),
//   en style ni en URLs (href/src): ahí no se ponen datos de la BD.
function escapeHtml(valor) {
    if (valor === null || valor === undefined) return '';
    return String(valor)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

// Teléfono como lo guarda la BD (SEC-17: exactamente 10 dígitos).
// Quita todo lo que no sea dígito; con 12 dígitos que empiezan en 52 (lada de
// México con +52), quita el 52. No valida: quien llama revisa que queden 10.
function normalizarTelefono(texto) {
    const digitos = String(texto || '').replace(/\D/g, '');
    if (digitos.length === 12 && digitos.startsWith('52')) return digitos.slice(2);
    return digitos;
}

// Calcula el estado y los días restantes de una vigencia
function calcularDiasRestantes(fechaHasta) {
    if (!fechaHasta) return { estado: 'Sin plan', dias: 0 };
    
    // Asumimos que fechaHasta es 'YYYY-MM-DD' de Postgres
    const hoy = new Date();
    hoy.setHours(0,0,0,0);
    
    const [year, month, day] = fechaHasta.split('-');
    const limite = new Date(year, month - 1, day);
    limite.setHours(0,0,0,0);
    
    const diffTime = limite.getTime() - hoy.getTime();
    const diffDays = Math.ceil(diffTime / (1000 * 60 * 60 * 24));
    
    if (diffDays < 0) return { estado: 'Vencido', dias: diffDays };
    if (diffDays === 0) return { estado: 'Vence hoy', dias: 0 };
    return { estado: 'Activo', dias: diffDays };
}

function normalizarTipoPlan(conceptos = []) {
    const plan = conceptos.find((item) => {
        if (!item || !item.concepto) return false;
        const concepto = String(item.concepto).toLowerCase();
        return ['clase', 'semana', 'mensual', 'mensualidad', 'combo'].includes(concepto);
    });

    if (!plan) return null;

    const concepto = String(plan.concepto).toLowerCase();
    if (concepto === 'mensualidad') return 'mensual';
    return concepto;
}

// Formateador de moneda
function formatearMoneda(cantidad) {
    return '$' + parseFloat(cantidad).toFixed(2) + ' MXN';
}
