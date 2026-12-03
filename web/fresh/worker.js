// fresh.coquina.cooking: a design preview of coquina.cooking in Bluegrass Digital's "fresh tech" template (Todd,
// 2026-12-03). Static files in public/, served by this Worker so every answer carries the same headers. Not for search
// (noindex here and in every page; canonical is https://coquina.cooking/). Pages the preview does not have (legal,
// recipes, kitchen notes, about, contact, features) are sent to the real site, which stays the only copy of them.
export const MAIN = 'https://coquina.cooking';
const ON_MAIN = /^\/(privacy|terms|delete-account|disclosure|about|contact|features|recipes|kitchen-notes)(\/|$)/;

const HEADERS = {
  'X-Robots-Tag': 'noindex',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'Content-Security-Policy':
    "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; font-src 'self'; connect-src 'self'; " +
    "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (ON_MAIN.test(url.pathname)) return Response.redirect(MAIN + url.pathname + url.search, 302);
    const res = await env.ASSETS.fetch(request);
    const out = new Response(res.body, res);
    for (const [k, v] of Object.entries(HEADERS)) out.headers.set(k, v);
    if (/^\/(img|fonts|assets)\//.test(url.pathname)) out.headers.set('Cache-Control', 'public, max-age=86400');
    return out;
  },
};
