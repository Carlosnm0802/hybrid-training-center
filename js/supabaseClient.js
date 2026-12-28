// OPS-03: el destino de Supabase se elige por el dominio EXACTO de la página.
// - Dominio de producción (Worker de Cloudflare) → proyecto real.
// - localhost / 127.0.0.1 → Supabase local (`npx supabase start`).
// - Cualquier otro (vistas previas, github.io, file://, copias) → sin cliente:
//   no se habla con ninguna base de datos y se muestra un aviso.
// Map.get compara la cadena completa: nada de endsWith, includes ni regex, y
// un subdominio o un dominio que solo «contenga» el de producción no entra.
// Temporal hasta ARQ-05, donde esto pasa a variables .env.
//
// Solo llaves publicables (AGENTS.md). La local es la predeterminada de toda
// instalación de la CLI de Supabase y solo sirve contra 127.0.0.1:54321.
const HTC_SUPABASE_LOCAL = {
    url: 'http://127.0.0.1:54321',
    key: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH'
};

const HTC_DESTINOS = new Map([
    ['hybrid-training-center.carlosnaresmon.workers.dev', {
        url: 'https://aurbzvmkbvcqjxuegllg.supabase.co',
        key: 'sb_publishable_MTmSqHrEGdHGgJWLLOBvlQ_QBEcnec-'
    }],
    ['localhost', HTC_SUPABASE_LOCAL],
    ['127.0.0.1', HTC_SUPABASE_LOCAL]
]);

const htcDestino = HTC_DESTINOS.get(window.location.hostname) || null;

// "supabaseClient" para no chocar con la librería global del CDN (window.supabase).
// null = este sitio no está conectado: los demás scripts no hacen nada.
const supabaseClient = htcDestino
    ? window.supabase.createClient(htcDestino.url, htcDestino.key)
    : null;

if (!supabaseClient) {
    document.addEventListener('DOMContentLoaded', () => {
        const aviso = document.createElement('main');
        aviso.setAttribute('role', 'alert');
        aviso.style.cssText = 'max-width: 32rem; margin: 15vh auto; padding: 2rem; text-align: center;';

        const titulo = document.createElement('h1');
        titulo.textContent = 'Hybrid Training Center';

        const texto = document.createElement('p');
        texto.textContent = 'Este sitio no está conectado a ninguna base de datos.';

        aviso.append(titulo, texto);
        document.body.replaceChildren(aviso);
    });
}
