// Intermediario del Catastro: el OVC corta las conexiones desde la IP del VPS, así que el panel le pide los
// servicios JSON a este Worker (CATASTRO_URL) y el Worker los pide al Catastro. Solo GET y solo /OVCServWeb/.
// ponytail: sin clave porque reenvía datos públicos del Catastro; añadir una cabecera secreta si alguien lo abusa.
const UPSTREAM = 'https://ovc.catastro.meh.es';

export default {
  async fetch(request) {
    const url = new URL(request.url);
    if (request.method !== 'GET' || !/^\/ovcservweb\//i.test(url.pathname)) {
      return new Response('Not found', { status: 404 });
    }
    const upstream = await fetch(UPSTREAM + url.pathname + url.search, {
      headers: { Accept: request.headers.get('Accept') || 'application/json' },
    });
    return new Response(upstream.body, {
      status: upstream.status,
      headers: { 'Content-Type': upstream.headers.get('Content-Type') || 'application/json' },
    });
  },
};
